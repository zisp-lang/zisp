//! The last pass: bytecode for the IR of one function, and for each
//! function inside it.

const std = @import("std");
const value = @import("../runtime/value.zig");
const eval_mod = @import("../eval/eval.zig");
const function = @import("../eval/function.zig");
const equality = @import("../runtime/equality.zig");
const bytecode = @import("bytecode.zig");
const ir = @import("ir.zig");
const compiler = @import("compiler.zig");

const Value = value.Value;
const Evaluator = eval_mod.Evaluator;
const Error = eval_mod.Error;
const Op = bytecode.Op;
const ValueId = ir.ValueId;
const BlockId = ir.BlockId;
const NONE = ir.NONE;

/// One value on the operand stack, and how many entries it counts for.
const Entry = struct { value: ValueId, width: u32 };

/// Something to do before an instruction: load a value kept in a slot,
/// or note the stack a block that continues from here starts with.
const Attachment = struct {
    seq: u32,
    load: ValueId = NONE,
    continued: BlockId = NONE,

    fn lessThan(_: void, a: Attachment, b: Attachment) bool {
        return a.seq < b.seq;
    }
};

const Fixup = struct { index: usize, block: BlockId, whole_word: bool };

const Store = struct { at: usize, op: Op, operand: u32 };

/// The passes over the blocks: the first finds the stack each block
/// starts with, the second how much code each block has, and the third
/// writes it.
const Pass = enum { entries, sizes, emit };

/// Bytecode for `f`, and for every function inside it.
pub fn compileFunction(ev: *Evaluator, arena: std.mem.Allocator, f: *ir.Function) Error!*bytecode.Code {
    try ir.selectRepresentations(f, arena);
    var low: Lowering = .{ .ev = ev, .arena = arena, .f = f };
    try low.prepare();
    low.pass = .entries;
    try low.run();
    low.pass = .sizes;
    try low.run();
    try low.layOut();
    low.pass = .emit;
    try low.run();
    return low.finish();
}

const Lowering = struct {
    ev: *Evaluator,
    arena: std.mem.Allocator,
    f: *ir.Function,
    pass: Pass = .entries,
    live: []bool = &.{},
    uses: []u32 = &.{},
    attachments: []std.ArrayListUnmanaged(Attachment) = &.{},
    entry: []?[]Entry = &.{},
    body_words: []u32 = &.{},
    /// Each block's place in the layout.
    position: []u32 = &.{},
    /// For each place in the layout, the place of the next block that
    /// has code, or the layout's length.
    next_code: []u32 = &.{},
    empty: []bool = &.{},
    states: std.AutoHashMapUnmanaged(u32, []Entry) = .empty,
    templates: std.AutoHashMapUnmanaged(*ir.Function, Value) = .empty,

    stack: std.ArrayListUnmanaged(Entry) = .empty,
    depth: u32 = 0,
    max_depth: u32 = 0,
    words: std.ArrayListUnmanaged(u32) = .empty,
    constants: std.ArrayListUnmanaged(Value) = .empty,
    tables: std.ArrayListUnmanaged([]BlockId) = .empty,
    labels: []u32 = &.{},
    fixups: std.ArrayListUnmanaged(Fixup) = .empty,
    call_sites: u32 = 0,
    positions: std.ArrayListUnmanaged(bytecode.Position) = .empty,
    source_file: ?[]const u8 = null,
    last_store: ?Store = null,
    block: BlockId = 0,
    layout_index: u32 = 0,
    block_start: usize = 0,
    /// A `not` left for the branch after it to test with `jump_if_true`.
    negated: bool = false,

    // --- before the passes ---

    fn prepare(self: *Lowering) Error!void {
        const f = self.f;
        for (f.insts.items) |*inst| {
            switch (inst.op) {
                .box_sf, .unbox_sf, .box_bool => if (!inst.erased) {
                    inst.erased = true;
                    try f.aliases.put(self.arena, inst.result, inst.operands[0].value);
                },
                else => {},
            }
        }
        self.live = try f.reachable(self.arena);
        self.uses = try ir.countUses(f, self.arena);
        const block_count = f.blocks.items.len;
        self.attachments = try self.arena.alloc(std.ArrayListUnmanaged(Attachment), f.insts.items.len);
        @memset(self.attachments, .empty);
        self.entry = try self.arena.alloc(?[]Entry, block_count);
        @memset(self.entry, null);
        self.entry[f.layout.items[0]] = &.{};
        self.body_words = try self.arena.alloc(u32, block_count);
        @memset(self.body_words, 1);
        self.labels = try self.arena.alloc(u32, block_count);
        self.position = try self.arena.alloc(u32, block_count);
        for (f.layout.items, 0..) |b, i| self.position[b] = @intCast(i);
        for (f.insts.items) |*inst| {
            if (inst.erased or inst.op == .branch_unbound) continue;
            for (inst.operands) |operand| try self.attachLoad(operand.value, operand.point);
        }
        for (f.blocks.items, 0..) |*block, b| {
            if (block.continues) |p| try self.attach(p, .{ .seq = p.seq, .continued = @intCast(b) });
            if (self.stackPhi(@intCast(b))) |phi| {
                for (phi.incoming.items) |in| try self.attachLoad(in.value, in.point);
            }
        }
        for (self.attachments) |*list| std.mem.sort(Attachment, list.items, {}, Attachment.lessThan);
    }

    fn attach(self: *Lowering, p: ir.Point, a: Attachment) Error!void {
        try self.attachments[p.before].append(self.arena, a);
    }

    fn attachLoad(self: *Lowering, v: ValueId, p: ir.Point) Error!void {
        const resolved = self.f.resolve(v);
        if (self.f.values.items[resolved].slot == NONE) return;
        try self.attach(p, .{ .seq = p.seq, .load = resolved });
    }

    /// The phi of `b` whose value control brings on the stack.
    fn stackPhi(self: *const Lowering, b: BlockId) ?*ir.Phi {
        for (self.f.blocks.items[b].phis.items) |*phi| {
            const info = self.f.values.items[phi.result];
            if (info.slot != NONE) continue;
            if (info.repr.isWord() or info.repr == .pending) return phi;
        }
        return null;
    }

    /// Which blocks hold no code, so that a jump over them to the block
    /// after is left out.
    fn layOut(self: *Lowering) Error!void {
        const layout = self.f.layout.items;
        self.next_code = try self.arena.alloc(u32, layout.len);
        self.empty = try self.arena.alloc(bool, self.f.blocks.items.len);
        @memset(self.empty, false);
        var next: u32 = @intCast(layout.len);
        var i = layout.len;
        while (i > 0) {
            i -= 1;
            const b = layout[i];
            self.next_code[i] = next;
            if (!self.live[b]) continue;
            const term = self.f.terminator(b);
            self.empty[b] = self.body_words[b] == 0 and term.op == .jump and self.landsAt(term.targets[0]) == next;
            if (!self.empty[b]) next = @intCast(i);
        }
    }

    /// The place in the layout of the code a jump to `b` goes to.
    fn landsAt(self: *const Lowering, b: BlockId) u32 {
        const at = self.position[b];
        return if (self.empty[b]) self.next_code[at] else at;
    }

    fn isNext(self: *const Lowering, b: BlockId) bool {
        return self.landsAt(b) == self.next_code[self.layout_index];
    }

    // --- one pass ---

    fn run(self: *Lowering) Error!void {
        self.words.clearRetainingCapacity();
        self.tables.clearRetainingCapacity();
        self.fixups.clearRetainingCapacity();
        self.positions.clearRetainingCapacity();
        self.states.clearRetainingCapacity();
        self.call_sites = 0;
        self.max_depth = 0;
        for (self.f.layout.items, 0..) |b, i| {
            if (self.pass == .emit and !self.live[b]) continue;
            self.block = b;
            self.layout_index = @intCast(i);
            self.labels[b] = @intCast(self.words.items.len);
            self.last_store = null;
            self.block_start = self.words.items.len;
            self.stack.clearRetainingCapacity();
            try self.stack.appendSlice(self.arena, self.entry[b].?);
            self.depth = 0;
            for (self.stack.items) |e| self.depth += e.width;
            self.noteDepth();
            const insts = self.f.blocks.items[b].insts.items;
            var skip: usize = 0;
            for (insts, 0..) |id, at| {
                for (self.attachments[id].items) |a| {
                    if (a.load != NONE) {
                        try self.load(a.load);
                    } else if (self.pass == .entries and self.entry[a.continued] == null) {
                        self.entry[a.continued] = try self.copyStack();
                    }
                }
                if (skip > 0) {
                    skip -= 1;
                    continue;
                }
                const inst = &self.f.insts.items[id];
                if (inst.erased) continue;
                skip = try self.lower(inst, insts[at + 1 ..]);
            }
        }
    }

    fn copyStack(self: *Lowering) Error![]Entry {
        return self.arena.dupe(Entry, self.stack.items);
    }

    fn noteDepth(self: *Lowering) void {
        if (self.depth > self.max_depth) self.max_depth = self.depth;
    }

    fn push(self: *Lowering, v: ValueId, width: u32) Error!void {
        try self.stack.append(self.arena, .{ .value = v, .width = width });
        self.depth += width;
        self.noteDepth();
    }

    fn pop(self: *Lowering) void {
        const e = self.stack.pop().?;
        self.depth -= e.width;
    }

    /// Take the operands of `inst` that are on the stack off it.
    fn consume(self: *Lowering, inst: *const ir.Inst) void {
        var count: usize = 0;
        for (inst.operands) |o| {
            if (self.onStack(o.value)) count += 1;
        }
        std.debug.assert(self.stack.items.len >= count);
        const base = self.stack.items.len - count;
        var at = base;
        for (inst.operands) |o| {
            const v = self.f.resolve(o.value);
            if (!self.onStack(v)) continue;
            std.debug.assert(self.stack.items[at].value == v);
            at += 1;
        }
        while (self.stack.items.len > base) self.pop();
    }

    fn onStack(self: *const Lowering, v: ValueId) bool {
        return switch (self.f.values.items[self.f.resolve(v)].repr) {
            .mv => false,
            else => true,
        };
    }

    /// Push `inst`'s result, and store it where it is kept, or drop it
    /// when nothing uses it.
    fn pushResult(self: *Lowering, inst: *const ir.Inst) Error!void {
        const v = inst.result;
        try self.push(v, 1);
        const slot = self.f.values.items[v].slot;
        if (slot != NONE) {
            try self.emitStore(.store_local, slot);
            self.pop();
        } else if (self.uses[v] == 0) {
            try self.emit(.pop, 0);
            self.pop();
        }
    }

    fn load(self: *Lowering, v: ValueId) Error!void {
        try self.emitLoad(.load_local, .store_local, self.f.values.items[v].slot);
        try self.push(v, 1);
    }

    // --- words ---

    fn emit(self: *Lowering, op: Op, a: u32) Error!void {
        try self.words.append(self.arena, bytecode.encode(op, a));
    }

    fn word(self: *Lowering, w: u32) Error!void {
        try self.words.append(self.arena, w);
    }

    fn emitStore(self: *Lowering, op: Op, a: u32) Error!void {
        try self.emit(op, a);
        self.last_store = .{ .at = self.words.items.len - 1, .op = op, .operand = a };
    }

    /// Load what the instruction just written stored with `dup` and the
    /// store instead.
    fn emitLoad(self: *Lowering, op: Op, store_op: Op, a: u32) Error!void {
        if (self.last_store) |s| {
            if (s.at == self.words.items.len - 1 and s.op == store_op and s.operand == a) {
                self.words.items[s.at] = bytecode.encode(.dup, 0);
                try self.emit(store_op, a);
                self.last_store = null;
                return;
            }
        }
        try self.emit(op, a);
    }

    fn labelWord(self: *Lowering, b: BlockId) Error!void {
        if (self.pass == .emit) try self.fixups.append(self.arena, .{ .index = self.words.items.len, .block = b, .whole_word = true });
        try self.word(0);
    }

    fn emitJump(self: *Lowering, op: Op, b: BlockId) Error!void {
        if (self.pass == .emit) try self.fixups.append(self.arena, .{ .index = self.words.items.len, .block = b, .whole_word = false });
        try self.emit(op, 0);
    }

    /// The pool entry for `v`. Constants that are `eql` share one, since
    /// `compile` keeps a literal the identical object it was in the form.
    fn constant(self: *Lowering, v: Value) Error!u32 {
        if (self.pass != .emit) return 0;
        for (self.constants.items, 0..) |held, i| {
            if (equality.eql(held, v)) return @intCast(i);
        }
        try self.constants.append(self.arena, v);
        return @intCast(self.constants.items.len - 1);
    }

    fn freshConstant(self: *Lowering, v: Value) Error!u32 {
        if (self.pass != .emit) return 0;
        try self.constants.append(self.arena, v);
        return @intCast(self.constants.items.len - 1);
    }

    fn loadConstant(self: *Lowering, k: Value) Error!void {
        if (k.equalsRaw(value.NIL)) {
            try self.emit(.load_nil, 0);
        } else if (k.equalsRaw(value.T)) {
            try self.emit(.load_t, 0);
        } else if (k.isFixnum() and k.toFixnum() >= bytecode.FIXNUM_IMMEDIATE_MIN and k.toFixnum() <= bytecode.FIXNUM_IMMEDIATE_MAX) {
            try self.emit(.load_fixnum, bytecode.fixnumOperand(k.toFixnum()));
        } else {
            try self.emit(.load_const, try self.constant(k));
        }
    }

    /// Note where the call about to be written was written in the
    /// source, under `(debug 3)`.
    fn notePosition(self: *Lowering, form: Value) Error!void {
        if (self.pass != .emit or self.f.lambda.policy.debug < 3 or form.raw == 0) return;
        const table = self.ev.positions orelse return;
        const pos = table.userPosition(form) orelse return;
        if (self.source_file == null) self.source_file = pos.file;
        try self.positions.append(self.arena, .{
            .pc = @intCast(self.words.items.len),
            .line = @intCast(pos.line),
            .column = @intCast(pos.column),
        });
    }

    fn template(self: *Lowering, child: *ir.Function) Error!Value {
        if (self.pass != .emit) return value.NIL;
        if (self.templates.get(child)) |held| return held;
        const code = try compileFunction(self.ev, self.arena, child);
        try compiler.addNativeCode(self.ev, self.arena, child, code);
        const made = try function.allocCompiled(self.ev.heap, code, &.{});
        try self.ev.pin(made);
        try self.templates.put(self.arena, child, made);
        return made;
    }

    /// Set the stack `b` starts with, the first time an edge reaches it.
    fn enter(self: *Lowering, b: BlockId, entries: []Entry) void {
        if (self.pass != .entries) return;
        if (self.entry[b] == null) self.entry[b] = entries;
    }

    // --- instructions ---

    /// Write `inst`, and say how many of the instructions after it,
    /// `rest`, it wrote too.
    fn lower(self: *Lowering, inst: *ir.Inst, rest: []const ir.InstId) Error!usize {
        switch (inst.op) {
            .@"const" => {
                try self.loadConstant(inst.k);
                try self.pushResult(inst);
            },
            .const_sf => {
                try self.emit(.load_const, try self.constant(inst.k));
                try self.pushResult(inst);
            },
            .param, .landing, .key_arg, .list_key => {},
            .rest_arg => try self.emit(.rest_arg, inst.a),
            .check_keys => {
                try self.emit(.check_keys, try self.freshConstant(inst.k));
                try self.word(inst.a);
            },
            .pop_list => {
                try self.emit(.pop_list, inst.a);
                try self.pushResult(inst);
            },
            .check_end => try self.emit(.check_end, inst.a),
            .check_list_keys => {
                try self.emit(.check_list_keys, try self.freshConstant(inst.k));
                try self.word(inst.a);
                try self.word(inst.b);
            },
            .load_slot => {
                try self.emitLoad(.load_local, .store_local, inst.a);
                try self.pushResult(inst);
            },
            .store_slot => try self.store(inst, .store_local, inst.a),
            .make_cell => try self.emit(.make_cell, inst.a),
            .load_cell => {
                try self.emitLoad(.load_cell, .store_cell, inst.a);
                try self.pushResult(inst);
            },
            .store_cell => try self.store(inst, .store_cell, inst.a),
            .load_closed => {
                try self.emit(.load_closed, inst.a);
                try self.pushResult(inst);
            },
            .load_closed_cell => {
                try self.emitLoad(.load_closed_cell, .store_closed_cell, inst.a);
                try self.pushResult(inst);
            },
            .store_closed_cell => try self.store(inst, .store_closed_cell, inst.a),
            .load_global => {
                try self.emitLoad(.load_global, .store_global, try self.constant(inst.k));
                try self.pushResult(inst);
            },
            .store_global => try self.store(inst, .store_global, try self.constant(inst.k)),
            .load_function => {
                try self.emit(.load_function, try self.constant(inst.k));
                try self.pushResult(inst);
            },
            .store_function => {
                self.consume(inst);
                try self.emit(.store_function, try self.constant(inst.k));
            },
            .proclaim => {
                try self.emit(.proclaim, try self.constant(inst.k));
                try self.word(inst.a);
            },
            .bind_special => {
                self.consume(inst);
                try self.emit(.bind_special, try self.constant(inst.k));
            },
            .unbind => try self.emit(.unbind, inst.a),
            .save_dynamic => try self.emit(.save_dynamic, inst.a),
            .restore_dynamic => try self.emit(.restore_dynamic, inst.a),
            .save_state => {
                try self.emit(.save_state, inst.a);
                try self.states.put(self.arena, inst.a, try self.copyStack());
            },
            .progv_bind => {
                self.consume(inst);
                try self.emit(.progv_bind, 0);
            },
            .make_closure => {
                self.consume(inst);
                const made = try self.template(inst.child.?);
                try self.emit(.make_closure, try self.constant(made));
                try self.word(@intCast(inst.operands.len));
                try self.pushResult(inst);
            },
            .call, .call_global, .apply, .call_spread => try self.lowerCall(inst),
            .spread_start => {
                try self.emit(.load_fixnum, 0);
                try self.push(NONE, 1);
                try self.emitStore(.store_local, inst.a);
                self.pop();
                try self.push(inst.result, 0);
            },
            .spread => {
                self.consume(inst);
                try self.emit(.mv_spread, inst.a);
                try self.push(inst.result, 0);
            },
            .to_mv, .values_list => {
                self.consume(inst);
                try self.emit(if (inst.op == .to_mv) .to_mv else .values_list, 0);
            },
            .values => {
                self.consume(inst);
                try self.emit(.values, @intCast(inst.operands.len));
            },
            .mv_primary => {
                try self.emit(.mv_primary, 0);
                try self.pushResult(inst);
            },
            .mv_list => {
                try self.emit(.mv_list, 0);
                try self.pushResult(inst);
            },
            .mv_ref => {
                var count: u32 = 1;
                for (rest) |id| {
                    const next = &self.f.insts.items[id];
                    if (next.op != .mv_ref or next.a != count) break;
                    count += 1;
                }
                try self.emit(.mv_push, count);
                try self.push(inst.result, 1);
                for (rest[0 .. count - 1]) |id| try self.push(self.f.insts.items[id].result, 1);
                return count - 1;
            },
            .save_mv => {
                try self.emit(.save_mv, 0);
                try self.push(inst.result, 1);
            },
            .restore_mv => {
                self.consume(inst);
                try self.emit(.restore_mv, 0);
            },
            .errors_ok => try self.emit(.errors_ok, 0),
            .enter_block => {
                try self.emit(.enter_block, inst.a);
                try self.labelWord(inst.targets[0]);
                try self.word(inst.b);
                self.enter(inst.targets[0], try self.copyStack());
            },
            .enter_tagbody => {
                try self.emit(.enter_tagbody, inst.a);
                try self.word(@intCast(self.tables.items.len));
                try self.word(inst.b);
                try self.tables.append(self.arena, inst.table);
                for (inst.table) |b| self.enter(b, try self.copyStack());
            },
            .enter_catch => {
                self.consume(inst);
                try self.emitJump(.enter_catch, inst.targets[0]);
                try self.word(inst.b);
                self.enter(inst.targets[0], try self.copyStack());
            },
            .enter_cleanup => {
                try self.emitJump(.enter_cleanup, inst.targets[0]);
                try self.word(inst.b);
                const phi = self.stackPhi(inst.targets[0]).?;
                const entries = try self.arena.alloc(Entry, self.stack.items.len + 1);
                @memcpy(entries[0..self.stack.items.len], self.stack.items);
                entries[self.stack.items.len] = .{ .value = phi.result, .width = 2 };
                self.enter(inst.targets[0], entries);
            },
            .enter_errors => {
                try self.emitJump(.enter_errors, inst.targets[0]);
                try self.word(inst.a);
                try self.word(inst.b);
                self.enter(inst.targets[0], try self.copyStack());
            },
            .leave => try self.emit(.leave, 0),
            .unwind => {
                try self.emit(.unwind, inst.a);
                try self.word(inst.b | (inst.c << 23));
                const kept: ?Entry = if (inst.c == 1) self.stack.items[self.stack.items.len - 1] else null;
                self.stack.clearRetainingCapacity();
                try self.stack.appendSlice(self.arena, self.states.get(inst.b).?);
                self.depth = 0;
                for (self.stack.items) |e| self.depth += e.width;
                if (kept) |e| try self.push(e.value, e.width);
            },
            .pending_normal => {
                self.consume(inst);
                try self.emit(.load_fixnum, bytecode.fixnumOperand(-1));
                try self.push(inst.result, 2);
            },
            .end_cleanup => {
                self.consume(inst);
                try self.emit(.end_cleanup, 0);
            },
            .check_type => {
                self.consume(inst);
                try self.emit(.check_type, try self.constant(inst.k));
                try self.pushResult(inst);
            },
            .interpret => try self.emit(.interpret, try self.constant(inst.k)),
            .copy => {
                self.consume(inst);
                try self.pushResult(inst);
            },
            .not => {
                self.consume(inst);
                if (self.testsNegation(inst, rest)) {
                    self.negated = true;
                    try self.push(inst.result, 1);
                } else {
                    try self.emit(.not, 0);
                    try self.pushResult(inst);
                }
            },
            .jump => try self.lowerJump(inst),
            .branch => {
                self.consume(inst);
                const op: Op = if (self.negated) .jump_if_true else .jump_if_nil;
                self.negated = false;
                self.endBlock();
                try self.emitJump(op, inst.targets[1]);
                if (self.pass != .emit or !self.isNext(inst.targets[0])) try self.emitJump(.jump, inst.targets[0]);
                try self.enterBoth(inst);
            },
            .branch_unbound => {
                const given = self.f.defining(self.f.resolve(inst.operands[0].value)).?;
                self.endBlock();
                switch (given.op) {
                    .param => try self.emit(.optional_arg, given.a),
                    .key_arg => {
                        try self.emit(.key_arg, try self.constant(given.k));
                        try self.word(self.f.values.items[given.result].slot);
                    },
                    else => {
                        try self.emit(.list_key, try self.constant(given.k));
                        try self.word(given.a);
                        try self.word(self.f.values.items[given.result].slot);
                    },
                }
                try self.labelWord(inst.targets[1]);
                std.debug.assert(self.pass != .emit or self.isNext(inst.targets[0]));
                try self.enterBoth(inst);
            },
            .branch_bound => {
                self.endBlock();
                try self.emit(.jump_if_bound, try self.constant(inst.k));
                try self.labelWord(inst.targets[0]);
                std.debug.assert(self.pass != .emit or self.isNext(inst.targets[1]));
                try self.enterBoth(inst);
            },
            .branch_atom => {
                self.endBlock();
                try self.emit(.jump_if_atom, inst.a);
                try self.labelWord(inst.targets[0]);
                std.debug.assert(self.pass != .emit or self.isNext(inst.targets[1]));
                try self.enterBoth(inst);
            },
            .@"return" => {
                self.consume(inst);
                self.endBlock();
                try self.emit(.@"return", 0);
            },
            .return_mv => {
                self.endBlock();
                try self.emit(.return_mv, 0);
            },
            .return_from => {
                self.consume(inst);
                self.endBlock();
                try self.emit(.return_from, 0);
            },
            .go => {
                self.consume(inst);
                self.endBlock();
                try self.emit(.go, inst.a);
            },
            .throw => {
                self.consume(inst);
                self.endBlock();
                try self.emit(.throw, 0);
            },
            .@"unreachable" => std.debug.assert(self.pass != .emit),
            else => {
                self.consume(inst);
                try self.emit(ir.primitiveInstruction(inst.op), 0);
                try self.pushResult(inst);
            },
        }
        return 0;
    }

    fn store(self: *Lowering, inst: *const ir.Inst, op: Op, a: u32) Error!void {
        self.consume(inst);
        try self.emitStore(op, a);
    }

    /// Whether the `not` `inst` is tested by the branch right after it
    /// and nothing else, so the branch can test its operand instead.
    fn testsNegation(self: *const Lowering, inst: *const ir.Inst, rest: []const ir.InstId) bool {
        if (rest.len == 0 or self.uses[inst.result] != 1) return false;
        const next = &self.f.insts.items[rest[0]];
        if (next.op != .branch or self.attachments[rest[0]].items.len != 0) return false;
        return self.f.resolve(next.operands[0].value) == inst.result;
    }

    /// Note that the code of the block ends here but for its last jump.
    fn endBlock(self: *Lowering) void {
        self.body_words[self.block] = @intCast(self.words.items.len - self.block_start);
    }

    fn enterBoth(self: *Lowering, inst: *const ir.Inst) Error!void {
        self.enter(inst.targets[0], try self.copyStack());
        self.enter(inst.targets[1], try self.copyStack());
    }

    fn lowerCall(self: *Lowering, inst: *const ir.Inst) Error!void {
        self.consume(inst);
        const argc: u32 = switch (inst.op) {
            .call, .apply => @intCast(inst.operands.len - 1),
            .call_global => @intCast(inst.operands.len),
            else => inst.a,
        };
        const operand = bytecode.callOperand(argc, inst.mode);
        switch (inst.op) {
            .call_global => {
                try self.notePosition(inst.form);
                try self.emit(.call_global, try self.constant(inst.k));
                try self.word(operand);
                try self.word(self.call_sites);
                self.call_sites += 1;
            },
            .call => {
                try self.notePosition(inst.form);
                try self.emit(.call, operand);
                try self.word(self.call_sites);
                self.call_sites += 1;
            },
            .apply => try self.emit(.apply, operand),
            else => try self.emit(.call_counted, operand),
        }
        switch (inst.mode) {
            .single => try self.pushResult(inst),
            .multiple => {},
            // A callee the machine cannot replace the frame with, such
            // as a native, returns here, and this returns what it did.
            .tail => {
                self.endBlock();
                try self.emit(.return_mv, 0);
            },
        }
    }

    fn lowerJump(self: *Lowering, inst: *const ir.Inst) Error!void {
        const target = inst.targets[0];
        const phi = self.stackPhi(target);
        var carried: ?Entry = null;
        if (phi) |p| {
            const incoming = for (p.incoming.items) |in| {
                if (in.pred == self.block) break self.f.resolve(in.value);
            } else unreachable;
            carried = self.stack.items[self.stack.items.len - 1];
            std.debug.assert(carried.?.value == incoming);
        }
        if (inst.exit) {
            if (self.entry[target]) |entries| {
                var target_depth: u32 = 0;
                for (entries) |e| target_depth += e.width;
                const extra = self.depth - target_depth;
                if (extra > 0) try self.emit(if (phi != null) .slide else .drop, extra);
            }
        } else if (self.pass == .entries and self.entry[target] == null) {
            const entries = try self.copyStack();
            if (phi) |p| entries[entries.len - 1].value = p.result;
            self.entry[target] = entries;
        }
        self.endBlock();
        if (self.pass == .emit and self.isNext(target)) return;
        try self.emitJump(.jump, target);
    }

    // --- the code object ---

    fn finish(self: *Lowering) Error!*bytecode.Code {
        for (self.fixups.items) |fix| {
            const target = self.labels[fix.block];
            if (fix.whole_word) {
                self.words.items[fix.index] = target;
            } else {
                const op = bytecode.opOf(self.words.items[fix.index]);
                self.words.items[fix.index] = bytecode.encode(op, target);
            }
        }
        const l = self.f.lambda;
        const allocator = self.ev.heap.allocator;
        const tables = try allocator.alloc([]const u32, self.tables.items.len);
        for (self.tables.items, 0..) |blocks, i| {
            const offsets = try allocator.alloc(u32, blocks.len);
            for (blocks, 0..) |b, j| offsets[j] = self.labels[b];
            tables[i] = offsets;
        }
        const positional: u32 = @intCast(l.required.len + l.optional.len);
        const caches = try allocator.alloc(bytecode.CallCache, self.call_sites);
        @memset(caches, .{});
        const slot_names = self.f.slot_names.items;
        const code = try allocator.create(bytecode.Code);
        code.* = .{
            .words = try allocator.dupe(u32, self.words.items),
            .constants = try allocator.dupe(Value, self.constants.items),
            .jump_tables = tables,
            .name = l.name,
            .required = @intCast(l.required.len),
            .optional = @intCast(l.optional.len),
            .takes_extra = l.rest != null or l.has_key,
            .locals = @as(u32, @intCast(slot_names.len)) - positional,
            .max_stack = self.max_depth + 2,
            .slot_names = try allocator.dupe(Value, slot_names),
            .function_slots = try allocator.dupe(u32, self.f.function_slots.items),
            .caches = caches,
            .check_args = l.policy.safety >= 1,
            .positions = try allocator.dupe(bytecode.Position, self.positions.items),
            .source_file = if (self.source_file) |file| try allocator.dupe(u8, file) else null,
        };
        // Variable names are kept for a listing or a debugger unless the
        // policy says debugging does not matter.
        if (l.policy.debug == 0) @memset(@constCast(code.slot_names), .{ .raw = 0 });
        try self.ev.registerCode(code);
        return code;
    }
};
