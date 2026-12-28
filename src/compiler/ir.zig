//! The compiler's intermediate representation: one function as SSA
//! values in basic blocks, between the typed tree and the bytecode.

const std = @import("std");
const value = @import("../runtime/value.zig");
const symbol_mod = @import("../runtime/symbol.zig");
const printer = @import("../runtime/printer.zig");
const bytecode = @import("bytecode.zig");
const convert = @import("convert.zig");

const Value = value.Value;
pub const Type = convert.Type;

pub const NONE: u32 = std.math.maxInt(u32);

pub const ValueId = u32;
pub const BlockId = u32;
pub const InstId = u32;

pub const Repr = enum {
    val,
    sf,
    bool,
    mv,
    saved,
    spread,
    pending,

    /// Whether a value of this representation is a word the stack or a
    /// slot holds.
    pub fn isWord(self: Repr) bool {
        return switch (self) {
            .val, .sf, .bool => true,
            else => false,
        };
    }
};

pub const Op = enum {
    @"const",
    const_sf,
    param,
    rest_arg,
    check_keys,
    key_arg,
    pop_list,
    check_end,
    list_key,
    check_list_keys,
    load_slot,
    store_slot,
    make_cell,
    load_cell,
    store_cell,
    load_closed,
    load_closed_cell,
    store_closed_cell,
    load_global,
    store_global,
    load_function,
    store_function,
    proclaim,
    bind_special,
    unbind,
    save_dynamic,
    restore_dynamic,
    save_state,
    progv_bind,
    make_closure,
    call,
    call_global,
    apply,
    spread_start,
    spread,
    call_spread,
    to_mv,
    values,
    values_list,
    mv_primary,
    mv_ref,
    mv_list,
    save_mv,
    restore_mv,
    errors_ok,
    enter_block,
    enter_tagbody,
    enter_catch,
    enter_cleanup,
    enter_errors,
    leave,
    unwind,
    landing,
    pending_normal,
    end_cleanup,
    add,
    sub,
    mul,
    inc,
    dec,
    less,
    greater,
    less_equal,
    greater_equal,
    num_equal,
    eq,
    not,
    cons,
    car,
    cdr,
    fix_add,
    fix_sub,
    fix_mul,
    fix_inc,
    fix_dec,
    fix_less,
    fix_greater,
    fix_less_equal,
    fix_greater_equal,
    fix_num_equal,
    sf_add,
    sf_sub,
    sf_mul,
    sf_less,
    sf_greater,
    sf_less_equal,
    sf_greater_equal,
    sf_num_equal,
    box_sf,
    unbox_sf,
    box_bool,
    check_type,
    interpret,
    copy,
    jump,
    branch,
    branch_unbound,
    branch_bound,
    branch_atom,
    @"return",
    return_mv,
    return_from,
    go,
    throw,
    @"unreachable",

    pub fn isCall(self: Op) bool {
        return switch (self) {
            .call, .call_global, .apply, .call_spread => true,
            else => false,
        };
    }
};

/// The IR op for a primitive the tree names by its bytecode instruction.
pub fn primitiveOp(op: bytecode.Op) Op {
    return switch (op) {
        .add => .add,
        .sub => .sub,
        .mul => .mul,
        .inc => .inc,
        .dec => .dec,
        .less => .less,
        .greater => .greater,
        .less_equal => .less_equal,
        .greater_equal => .greater_equal,
        .num_equal => .num_equal,
        .eq => .eq,
        .not => .not,
        .cons => .cons,
        .car => .car,
        .cdr => .cdr,
        .add_fixnums => .fix_add,
        .sub_fixnums => .fix_sub,
        .mul_fixnums => .fix_mul,
        .inc_fixnum => .fix_inc,
        .dec_fixnum => .fix_dec,
        .less_fixnums => .fix_less,
        .greater_fixnums => .fix_greater,
        .less_equal_fixnums => .fix_less_equal,
        .greater_equal_fixnums => .fix_greater_equal,
        .num_equal_fixnums => .fix_num_equal,
        .add_single_floats => .sf_add,
        .sub_single_floats => .sf_sub,
        .mul_single_floats => .sf_mul,
        .less_single_floats => .sf_less,
        .greater_single_floats => .sf_greater,
        .less_equal_single_floats => .sf_less_equal,
        .greater_equal_single_floats => .sf_greater_equal,
        else => .sf_num_equal,
    };
}

/// The bytecode instruction a primitive op lowers to.
pub fn primitiveInstruction(op: Op) bytecode.Op {
    return switch (op) {
        .add => .add,
        .sub => .sub,
        .mul => .mul,
        .inc => .inc,
        .dec => .dec,
        .less => .less,
        .greater => .greater,
        .less_equal => .less_equal,
        .greater_equal => .greater_equal,
        .num_equal => .num_equal,
        .eq => .eq,
        .not => .not,
        .cons => .cons,
        .car => .car,
        .cdr => .cdr,
        .fix_add => .add_fixnums,
        .fix_sub => .sub_fixnums,
        .fix_mul => .mul_fixnums,
        .fix_inc => .inc_fixnum,
        .fix_dec => .dec_fixnum,
        .fix_less => .less_fixnums,
        .fix_greater => .greater_fixnums,
        .fix_less_equal => .less_equal_fixnums,
        .fix_greater_equal => .greater_equal_fixnums,
        .fix_num_equal => .num_equal_fixnums,
        .sf_add => .add_single_floats,
        .sf_sub => .sub_single_floats,
        .sf_mul => .mul_single_floats,
        .sf_less => .less_single_floats,
        .sf_greater => .greater_single_floats,
        .sf_less_equal => .less_equal_single_floats,
        .sf_greater_equal => .greater_equal_single_floats,
        .sf_num_equal => .num_equal_single_floats,
        else => unreachable,
    };
}

/// What a primitive op's result is.
pub fn primitiveRepr(op: Op) Repr {
    return switch (op) {
        .less, .greater, .less_equal, .greater_equal, .num_equal, .eq, .not => .bool,
        .fix_less, .fix_greater, .fix_less_equal, .fix_greater_equal, .fix_num_equal => .bool,
        .sf_less, .sf_greater, .sf_less_equal, .sf_greater_equal, .sf_num_equal => .bool,
        .sf_add, .sf_sub, .sf_mul => .sf,
        else => .val,
    };
}

pub fn isSingleFloatOp(op: Op) bool {
    return switch (op) {
        .sf_add, .sf_sub, .sf_mul, .sf_less, .sf_greater, .sf_less_equal, .sf_greater_equal, .sf_num_equal => true,
        else => false,
    };
}

/// A place in building order: before the instruction that was at
/// `index` of `block` when it was taken, which `before` names once
/// building is done. `seq` orders points taken at one place.
pub const Point = struct {
    block: BlockId,
    index: u32,
    seq: u32,
    before: InstId = NONE,
};

/// An operand, and where the value is loaded for it when it is kept in
/// a slot: where the form it came from ended.
pub const Operand = struct { value: ValueId, point: Point };

pub const Inst = struct {
    op: Op,
    block: BlockId = NONE,
    result: ValueId = NONE,
    operands: []Operand = &.{},
    /// A constant, symbol, keyword, type specifier or form.
    k: Value = .{ .raw = 0 },
    a: u32 = 0,
    b: u32 = 0,
    c: u32 = 0,
    mode: bytecode.Mode = .single,
    targets: [2]BlockId = .{ NONE, NONE },
    table: []BlockId = &.{},
    child: ?*Function = null,
    /// The call as written, for its source position.
    form: Value = .{ .raw = 0 },
    /// A `jump` that leaves for an enclosing block or tag, past values
    /// left on the stack.
    exit: bool = false,
    /// Removed: it stands for nothing in the code.
    erased: bool = false,

    pub fn isTerminator(self: *const Inst) bool {
        return switch (self.op) {
            .jump, .branch, .branch_unbound, .branch_bound, .branch_atom, .@"return", .return_mv, .return_from, .go, .throw, .@"unreachable" => true,
            .call, .call_global, .apply, .call_spread => self.mode == .tail,
            else => false,
        };
    }
};

pub const Incoming = struct { pred: BlockId, value: ValueId, point: Point };

pub const Phi = struct {
    result: ValueId,
    incoming: std.ArrayListUnmanaged(Incoming) = .empty,
};

pub const ValueInfo = struct {
    repr: Repr,
    type: Type = .unknown,
    /// The instruction that defines it, or NONE for a phi.
    inst: InstId = NONE,
    /// The block whose phi it is.
    phi_block: BlockId = NONE,
    /// The frame slot it is kept in, for the value of a variable, a
    /// parameter, or another value a slot holds.
    slot: u32 = NONE,
    variable: ?*convert.Var = null,
};

pub const Block = struct {
    phis: std.ArrayListUnmanaged(Phi) = .empty,
    insts: std.ArrayListUnmanaged(InstId) = .empty,
    /// Its place in source order, once building has reached it.
    order: u32 = NONE,
    /// For a block started after a terminator, which no edge reaches:
    /// where the form it continues from began.
    continues: ?Point = null,
};

pub const Function = struct {
    lambda: *convert.Lambda,
    insts: std.ArrayListUnmanaged(Inst) = .empty,
    values: std.ArrayListUnmanaged(ValueInfo) = .empty,
    blocks: std.ArrayListUnmanaged(Block) = .empty,
    /// The blocks in source order.
    layout: std.ArrayListUnmanaged(BlockId) = .empty,
    /// The symbol each slot was bound for, or raw 0.
    slot_names: std.ArrayListUnmanaged(Value) = .empty,
    function_slots: std.ArrayListUnmanaged(u32) = .empty,
    /// Values one of whose uses was replaced by another value.
    aliases: std.AutoHashMapUnmanaged(ValueId, ValueId) = .empty,

    pub fn terminator(self: *const Function, b: BlockId) *Inst {
        const insts = self.blocks.items[b].insts.items;
        return &self.insts.items[insts[insts.len - 1]];
    }

    pub fn info(self: *const Function, v: ValueId) *ValueInfo {
        return &self.values.items[v];
    }

    pub fn defining(self: *const Function, v: ValueId) ?*Inst {
        const i = self.values.items[v].inst;
        if (i == NONE) return null;
        return &self.insts.items[i];
    }

    /// What `v` stands for once replaced values are followed.
    pub fn resolve(self: *const Function, v: ValueId) ValueId {
        var at = v;
        while (self.aliases.get(at)) |next| at = next;
        return at;
    }

    /// The blocks control can go to from `b`, besides where its
    /// instructions raise to.
    pub fn successors(self: *const Function, b: BlockId, out: *std.ArrayListUnmanaged(BlockId), allocator: std.mem.Allocator) !void {
        for (self.blocks.items[b].insts.items) |id| {
            const inst = &self.insts.items[id];
            switch (inst.op) {
                .enter_block, .enter_catch, .enter_cleanup, .enter_errors => try out.append(allocator, inst.targets[0]),
                .enter_tagbody => try out.appendSlice(allocator, inst.table),
                .jump => try out.append(allocator, inst.targets[0]),
                .branch, .branch_unbound, .branch_bound, .branch_atom => {
                    try out.append(allocator, inst.targets[0]);
                    try out.append(allocator, inst.targets[1]);
                },
                else => {},
            }
        }
    }

    /// Which blocks a path from the entry reaches.
    pub fn reachable(self: *const Function, allocator: std.mem.Allocator) ![]bool {
        const seen = try allocator.alloc(bool, self.blocks.items.len);
        @memset(seen, false);
        var work: std.ArrayListUnmanaged(BlockId) = .empty;
        var next: std.ArrayListUnmanaged(BlockId) = .empty;
        try work.append(allocator, self.layout.items[0]);
        seen[self.layout.items[0]] = true;
        while (work.pop()) |b| {
            next.clearRetainingCapacity();
            try self.successors(b, &next, allocator);
            for (next.items) |s| {
                if (seen[s]) continue;
                seen[s] = true;
                try work.append(allocator, s);
            }
        }
        return seen;
    }

    /// Write the reachable blocks as text, numbered in source order.
    pub fn write(self: *const Function, w: *std.Io.Writer, allocator: std.mem.Allocator) !void {
        const live = try self.reachable(allocator);
        const number = try allocator.alloc(u32, self.blocks.items.len);
        var count: u32 = 0;
        for (self.layout.items) |b| {
            if (!live[b]) continue;
            number[b] = count;
            count += 1;
        }
        var first = true;
        for (self.layout.items) |b| {
            if (!live[b]) continue;
            if (!first) try w.writeByte('\n');
            first = false;
            try w.print("B{d}:\n", .{number[b]});
            const block = &self.blocks.items[b];
            for (block.phis.items) |phi| {
                try w.print("  %{d} = phi", .{phi.result});
                for (phi.incoming.items) |in| {
                    if (!live[in.pred]) continue;
                    try w.print(" [B{d}: %{d}]", .{ number[in.pred], self.resolve(in.value) });
                }
                try self.writeResultNote(w, phi.result);
            }
            for (block.insts.items) |id| {
                const inst = &self.insts.items[id];
                if (inst.erased) continue;
                try w.writeAll("  ");
                if (inst.result != NONE) try w.print("%{d} = ", .{inst.result});
                try w.writeAll(@tagName(inst.op));
                try self.writeImmediates(w, inst, number, allocator);
                if (inst.result != NONE) {
                    try self.writeResultNote(w, inst.result);
                } else {
                    try w.writeByte('\n');
                }
            }
        }
    }

    fn writeImmediates(self: *const Function, w: *std.Io.Writer, inst: *const Inst, number: []const u32, allocator: std.mem.Allocator) !void {
        var sep: []const u8 = " ";
        switch (inst.op) {
            .@"const", .const_sf, .load_global, .store_global, .load_function, .store_function, .bind_special, .call_global, .check_type, .branch_bound => {
                try w.writeAll(sep);
                try printer.prin1(allocator, w, inst.k);
                sep = ", ";
            },
            .param, .rest_arg, .pop_list, .check_end, .load_slot, .store_slot, .make_cell, .load_cell, .store_cell, .load_closed, .load_closed_cell, .store_closed_cell, .unbind, .save_dynamic, .restore_dynamic, .save_state, .mv_ref, .branch_atom => {
                try w.print("{s}{d}", .{ sep, inst.a });
                sep = ", ";
            },
            else => {},
        }
        for (inst.operands) |operand| {
            try w.print("{s}%{d}", .{ sep, self.resolve(operand.value) });
            sep = ", ";
        }
        if (inst.op == .go) try w.print("{s}{d}", .{ sep, inst.a });
        if (inst.op.isCall()) try w.print("{s}{s}", .{ sep, @tagName(inst.mode) });
        for (inst.targets) |t| {
            if (t == NONE) continue;
            try w.print("{s}B{d}", .{ sep, number[t] });
            sep = ", ";
        }
    }

    fn writeResultNote(self: *const Function, w: *std.Io.Writer, v: ValueId) !void {
        const v_info = self.values.items[v];
        try w.print(" : {s}", .{@tagName(v_info.repr)});
        if (v_info.repr.isWord() and v_info.repr != .bool) {
            switch (v_info.type) {
                .unknown => try w.writeAll(" unknown"),
                .single_float => try w.writeAll(" single_float"),
                .single_float_array => try w.writeAll(" single_float_array"),
                .fixnum => |r| if (r.lo == convert.Range.all.lo and r.hi == convert.Range.all.hi) {
                    try w.writeAll(" fixnum");
                } else {
                    try w.print(" fixnum[{d},{d}]", .{ r.lo, r.hi });
                },
            }
        }
        if (v_info.variable) |variable| {
            if (variable.sym.raw != 0 and symbol_mod.symbol(variable.sym).home != null) try w.print("  ; {s}", .{symbol_mod.symbol(variable.sym).name});
        }
        try w.writeByte('\n');
    }
};

/// Keep single-floats unboxed where the boxing can be moved out: through
/// a variable's binding, through a phi whose every incoming value is
/// boxed, and where an unboxing undoes a boxing.
pub fn selectRepresentations(f: *Function, allocator: std.mem.Allocator) !void {
    try foldKnownValues(f, allocator);
    // A check of a value float arithmetic just made, or of a constant,
    // cannot fail.
    for (f.insts.items) |*inst| {
        if (inst.op != .check_type or inst.erased) continue;
        const checked = f.resolve(inst.operands[0].value);
        const maker = f.defining(checked) orelse continue;
        if (maker.op != .box_sf and maker.op != .@"const") continue;
        if (!satisfies(f.values.items[checked].type, inst.k)) continue;
        inst.erased = true;
        try f.aliases.put(allocator, inst.result, checked);
    }
    var uses: std.ArrayListUnmanaged(u32) = .fromOwnedSlice(try countUses(f, allocator));
    // A variable bound to a boxed single-float, or to a single-float
    // constant, holds the float, boxed after the binding for the uses
    // that want a word.
    const inst_count = f.insts.items.len;
    for (0..inst_count) |i| {
        const inst = &f.insts.items[i];
        if (inst.op != .copy or inst.erased) continue;
        const boxed = f.resolve(inst.operands[0].value);
        if (uses.items[boxed] != 1) continue;
        const maker = f.defining(boxed) orelse continue;
        if (maker.op == .box_sf) {
            inst.operands[0].value = maker.operands[0].value;
            maker.erased = true;
        } else if (maker.op == .@"const" and maker.k.isSingleFloat()) {
            maker.op = .const_sf;
            f.values.items[boxed].repr = .sf;
        } else continue;
        const copy_result = inst.result;
        f.values.items[copy_result].repr = .sf;
        const boxing = try insertAfter(f, allocator, @intCast(i), .box_sf, copy_result);
        try replaceUses(f, copy_result, boxing);
        try uses.append(allocator, uses.items[copy_result]);
        uses.items[copy_result] = 1;
    }
    var changed = true;
    while (changed) {
        changed = false;
        for (f.blocks.items, 0..) |*block, b| {
            for (block.phis.items) |*phi| {
                if (f.values.items[phi.result].repr != .val) continue;
                if (phi.incoming.items.len == 0) continue;
                var all_boxed = true;
                for (phi.incoming.items) |in| {
                    const box = f.defining(f.resolve(in.value)) orelse {
                        all_boxed = false;
                        break;
                    };
                    if (box.op != .box_sf or box.erased) all_boxed = false;
                }
                if (!all_boxed) continue;
                for (phi.incoming.items) |*in| in.value = f.defining(f.resolve(in.value)).?.operands[0].value;
                f.values.items[phi.result].repr = .sf;
                const boxing = try insertAtStart(f, allocator, @intCast(b), phi.result);
                try replaceUses(f, phi.result, boxing);
                changed = true;
            }
        }
        for (f.insts.items) |*inst| {
            if (inst.op != .unbox_sf or inst.erased) continue;
            const box = f.defining(f.resolve(inst.operands[0].value)) orelse continue;
            if (box.op != .box_sf or box.erased) continue;
            inst.erased = true;
            try f.aliases.put(allocator, inst.result, box.operands[0].value);
            changed = true;
        }
    }
    const live_uses = try countUses(f, allocator);
    for (f.insts.items) |*inst| {
        if ((inst.op == .box_sf or inst.op == .unbox_sf) and !inst.erased and live_uses[inst.result] == 0) inst.erased = true;
    }
}

/// Have a read of one value of values a `to_mv` or a `values` made read
/// the value it is, and drop the values once nothing reads them. A call
/// for multiple values whose readers all read its first value returns
/// one value instead.
fn foldKnownValues(f: *Function, allocator: std.mem.Allocator) !void {
    try foldPrimaryCalls(f, allocator);
    var folded = false;
    for (f.insts.items) |*inst| {
        if (inst.erased or (inst.op != .mv_ref and inst.op != .mv_primary)) continue;
        const maker = f.defining(f.resolve(inst.operands[0].value)) orelse continue;
        if (maker.erased or (maker.op != .to_mv and maker.op != .values)) continue;
        const index: usize = if (inst.op == .mv_ref) inst.a else 0;
        folded = true;
        if (index < maker.operands.len) {
            inst.erased = true;
            try f.aliases.put(allocator, inst.result, f.resolve(maker.operands[index].value));
        } else {
            inst.op = .@"const";
            inst.k = value.NIL;
            inst.operands = &.{};
        }
    }
    if (!folded) return;
    const uses = try countUses(f, allocator);
    for (f.insts.items) |*inst| {
        if ((inst.op == .to_mv or inst.op == .values) and !inst.erased and uses[inst.result] == 0) inst.erased = true;
    }
}

fn foldPrimaryCalls(f: *Function, allocator: std.mem.Allocator) !void {
    const uses = try countUses(f, allocator);
    const primary_reads = try allocator.alloc(u32, f.values.items.len);
    @memset(primary_reads, 0);
    for (f.insts.items) |*inst| {
        if (inst.erased) continue;
        const primary = inst.op == .mv_primary or (inst.op == .mv_ref and inst.a == 0);
        if (primary) primary_reads[f.resolve(inst.operands[0].value)] += 1;
    }
    for (f.insts.items) |*inst| {
        if (inst.erased or !inst.op.isCall() or inst.mode != .multiple) continue;
        if (uses[inst.result] == 0 or uses[inst.result] != primary_reads[inst.result]) continue;
        inst.mode = .single;
        f.values.items[inst.result].repr = .val;
    }
    for (f.insts.items) |*inst| {
        if (inst.erased or (inst.op != .mv_ref and inst.op != .mv_primary)) continue;
        const maker = f.defining(f.resolve(inst.operands[0].value)) orelse continue;
        if (!maker.op.isCall() or maker.mode != .single) continue;
        inst.erased = true;
        try f.aliases.put(allocator, inst.result, maker.result);
    }
}

/// Whether every value of type `t` is of the type `spec` names.
fn satisfies(t: Type, spec: Value) bool {
    return switch (convert.specType(spec)) {
        .unknown => false,
        .single_float => t == .single_float,
        .single_float_array => false,
        .fixnum => |r| t == .fixnum and t.fixnum.lo >= r.lo and t.fixnum.hi <= r.hi,
    };
}

/// How many operands and phi inputs name each value.
pub fn countUses(f: *const Function, allocator: std.mem.Allocator) ![]u32 {
    const uses = try allocator.alloc(u32, f.values.items.len);
    @memset(uses, 0);
    for (f.insts.items) |*inst| {
        if (inst.erased) continue;
        for (inst.operands) |operand| uses[f.resolve(operand.value)] += 1;
    }
    for (f.blocks.items) |*block| {
        for (block.phis.items) |phi| {
            for (phi.incoming.items) |in| uses[f.resolve(in.value)] += 1;
        }
    }
    return uses;
}

fn newConversion(f: *Function, allocator: std.mem.Allocator, block: BlockId, op: Op, operand: ValueId) !InstId {
    const result: ValueId = @intCast(f.values.items.len);
    const id: InstId = @intCast(f.insts.items.len);
    try f.values.append(allocator, .{ .repr = .val, .type = .single_float, .inst = id });
    const operands = try allocator.alloc(Operand, 1);
    operands[0] = .{ .value = operand, .point = .{ .block = block, .index = 0, .seq = 0, .before = id } };
    try f.insts.append(allocator, .{ .op = op, .block = block, .result = result, .operands = operands });
    return id;
}

fn insertAfter(f: *Function, allocator: std.mem.Allocator, after: InstId, op: Op, operand: ValueId) !ValueId {
    const block = f.insts.items[after].block;
    const id = try newConversion(f, allocator, block, op, operand);
    const list = &f.blocks.items[block].insts;
    const at = std.mem.indexOfScalar(InstId, list.items, after).?;
    try list.insert(allocator, at + 1, id);
    return f.insts.items[id].result;
}

fn insertAtStart(f: *Function, allocator: std.mem.Allocator, block: BlockId, operand: ValueId) !ValueId {
    const id = try newConversion(f, allocator, block, .box_sf, operand);
    try f.blocks.items[block].insts.insert(allocator, 0, id);
    return f.insts.items[id].result;
}

/// Have every use of `old` but the one in `by`'s own definition name `by`.
fn replaceUses(f: *Function, old: ValueId, by: ValueId) !void {
    const keeper = f.values.items[by].inst;
    for (f.insts.items, 0..) |*inst, id| {
        if (id == keeper) continue;
        for (inst.operands) |*operand| {
            if (f.resolve(operand.value) == old) operand.value = by;
        }
    }
    for (f.blocks.items) |*block| {
        for (block.phis.items) |*phi| {
            for (phi.incoming.items) |*in| {
                if (f.resolve(in.value) == old) in.value = by;
            }
        }
    }
}
