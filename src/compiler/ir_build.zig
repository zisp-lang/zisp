//! Building the IR of one function, and of each function inside it,
//! from the typed tree.

const std = @import("std");
const value = @import("../runtime/value.zig");
const eval_mod = @import("../eval/eval.zig");
const bytecode = @import("bytecode.zig");
const convert = @import("convert.zig");
const ir = @import("ir.zig");

const Value = value.Value;
const Evaluator = eval_mod.Evaluator;
const Error = eval_mod.Error;
const Node = convert.Node;
const Lambda = convert.Lambda;
const Var = convert.Var;
const Target = convert.Target;
const Type = ir.Type;
const ValueId = ir.ValueId;
const BlockId = ir.BlockId;
const Operand = ir.Operand;
const Point = ir.Point;
const NONE = ir.NONE;

/// Where a form's result goes.
const Ctx = enum { effect, single, multiple, tail };

/// The value a join's phi stands for, besides the variables.
const JoinValue = enum { none, val, mv, pending };

const BlockScope = struct {
    block: *convert.Block,
    ctx: Ctx,
    level: u32,
    end: BlockId,
    state_slot: ?u32,
    tail: bool,
};

const TagbodyScope = struct {
    tagbody: *convert.Tagbody,
    level: u32,
    blocks: []BlockId,
    state_slot: ?u32,
};

/// Something an exit to an enclosing block or tag passes through.
const Scope = union(enum) {
    block: BlockScope,
    tagbody: TagbodyScope,
    handler,
    special,
    unknown_depth,
};

/// An edge to a block building has not reached, with each variable's
/// value along it.
const Edge = struct { pred: BlockId, defs: []ValueId, value: ValueId, point: Point };

/// A phi at a tag, which a `go` further on adds an input to.
const LoopPhi = struct { index: u32, phi: u32 };

pub fn build(ev: *Evaluator, arena: std.mem.Allocator, l: *Lambda, types: *const std.AutoHashMapUnmanaged(*Node, Type)) Error!*ir.Function {
    const f = try arena.create(ir.Function);
    f.* = .{ .lambda = l };
    var b: Builder = .{ .ev = ev, .arena = arena, .f = f, .lambda = l, .types = types };
    try b.scanLambda(l);
    b.cur = try b.newBlock();
    _ = try b.startBlock(b.cur, .none, false);
    const specials = try b.prologue(l);
    if (specials > 0) {
        const start = b.point();
        const m = try b.compile(l.body, .multiple);
        try b.terminate(.{ .op = .return_mv, .operands = try b.operands(&.{b.operand(m)}) }, start);
    } else {
        _ = try b.compile(l.body, .tail);
    }
    try b.closeBlock();
    try b.finish();
    return f;
}

const Builder = struct {
    ev: *Evaluator,
    arena: std.mem.Allocator,
    f: *ir.Function,
    lambda: *Lambda,
    types: *const std.AutoHashMapUnmanaged(*Node, Type),
    cur: BlockId = 0,
    seq: u32 = 0,
    level: u32 = 0,
    scopes: std.ArrayListUnmanaged(Scope) = .empty,
    var_index: std.AutoHashMapUnmanaged(*Var, u32) = .empty,
    /// The variable each index of `defs` is for.
    indexed: std.ArrayListUnmanaged(*Var) = .empty,
    /// The current value of each variable kept as values, by index, or
    /// NONE where it is not bound.
    defs: std.ArrayListUnmanaged(ValueId) = .empty,
    /// Lexical variables kept in their slots instead of as values.
    slot_mode: std.AutoHashMapUnmanaged(*Var, void) = .empty,
    bind_depth: std.AutoHashMapUnmanaged(*Var, u32) = .empty,
    edges: std.AutoHashMapUnmanaged(BlockId, std.ArrayListUnmanaged(Edge)) = .empty,
    loop_phis: std.AutoHashMapUnmanaged(BlockId, []LoopPhi) = .empty,

    // --- blocks, values and instructions ---

    fn point(self: *Builder) Point {
        self.seq += 1;
        return .{ .block = self.cur, .index = @intCast(self.f.blocks.items[self.cur].insts.items.len), .seq = self.seq };
    }

    fn operand(self: *Builder, v: ValueId) Operand {
        return .{ .value = v, .point = self.point() };
    }

    fn operands(self: *Builder, list: []const Operand) Error![]Operand {
        return self.arena.dupe(Operand, list);
    }

    fn newBlock(self: *Builder) Error!BlockId {
        try self.f.blocks.append(self.arena, .{});
        return @intCast(self.f.blocks.items.len - 1);
    }

    fn newValue(self: *Builder, repr: ir.Repr, t: Type) Error!ValueId {
        try self.f.values.append(self.arena, .{ .repr = repr, .type = t });
        return @intCast(self.f.values.items.len - 1);
    }

    fn add(self: *Builder, inst: ir.Inst) Error!ir.InstId {
        var held = inst;
        held.block = self.cur;
        const id: ir.InstId = @intCast(self.f.insts.items.len);
        try self.f.insts.append(self.arena, held);
        try self.f.blocks.items[self.cur].insts.append(self.arena, id);
        return id;
    }

    fn addValue(self: *Builder, inst: ir.Inst, repr: ir.Repr, t: Type) Error!ValueId {
        const v = try self.newValue(repr, t);
        var held = inst;
        held.result = v;
        self.f.values.items[v].inst = try self.add(held);
        return v;
    }

    fn unary(self: *Builder, op: ir.Op, x: Operand, repr: ir.Repr, t: Type) Error!ValueId {
        return self.addValue(.{ .op = op, .operands = try self.operands(&.{x}) }, repr, t);
    }

    fn typeOf(self: *Builder, v: ValueId) Type {
        return self.f.values.items[v].type;
    }

    fn nodeType(self: *Builder, n: *Node) Type {
        return self.types.get(n) orelse .unknown;
    }

    fn terminated(self: *Builder) bool {
        const insts = self.f.blocks.items[self.cur].insts.items;
        return insts.len > 0 and self.f.insts.items[insts[insts.len - 1]].isTerminator();
    }

    /// End the current block, which nothing reaches, if it is open.
    fn closeBlock(self: *Builder) Error!void {
        if (!self.terminated()) _ = try self.add(.{ .op = .@"unreachable" });
    }

    /// Append the terminator `inst` and go on in a block no edge
    /// reaches, which stands for what follows the form begun at `start`.
    fn terminate(self: *Builder, inst: ir.Inst, start: Point) Error!void {
        _ = try self.add(inst);
        const b = try self.newBlock();
        self.f.blocks.items[b].continues = start;
        _ = try self.startBlock(b, .none, false);
    }

    /// Go on in `b`, with a phi for each variable whose value differs
    /// along the edges into it, and one for the join's value when
    /// `join` asks for one. At a tag, which a `go` from further on can
    /// reach, every variable something assigns gets a phi.
    fn startBlock(self: *Builder, b: BlockId, join: JoinValue, tag: bool) Error!ValueId {
        if (self.f.layout.items.len > 0) try self.closeBlock();
        self.cur = b;
        const block = &self.f.blocks.items[b];
        block.order = @intCast(self.f.layout.items.len);
        try self.f.layout.append(self.arena, b);
        const edges: []Edge = if (self.edges.getPtr(b)) |list| list.items else &.{};
        if (edges.len > 0) {
            self.restore(edges[0].defs);
            for (self.defs.items, 0..) |*current, i| {
                if (current.* == NONE) continue;
                var differs = tag and self.indexed.items[i].assigned;
                for (edges[1..]) |e| {
                    const along = if (i < e.defs.len) e.defs[i] else NONE;
                    if (along == NONE) {
                        current.* = NONE;
                        break;
                    }
                    if (along != current.*) differs = true;
                }
                if (current.* == NONE or !differs) continue;
                current.* = try self.variablePhi(b, @intCast(i), edges);
            }
        }
        if (tag) {
            var phis: std.ArrayListUnmanaged(LoopPhi) = .empty;
            for (self.f.blocks.items[b].phis.items, 0..) |phi, p| {
                const v = self.f.values.items[phi.result].variable.?;
                try phis.append(self.arena, .{ .index = self.var_index.get(v).?, .phi = @intCast(p) });
            }
            try self.loop_phis.put(self.arena, b, phis.items);
        }
        if (join == .none) return NONE;
        const repr: ir.Repr = switch (join) {
            .val => .val,
            .mv => .mv,
            else => .pending,
        };
        const result = try self.newValue(repr, .unknown);
        self.f.values.items[result].phi_block = b;
        var phi: ir.Phi = .{ .result = result };
        for (edges) |e| {
            if (e.value == NONE) continue;
            try phi.incoming.append(self.arena, .{ .pred = e.pred, .value = e.value, .point = e.point });
        }
        try self.f.blocks.items[b].phis.append(self.arena, phi);
        return result;
    }

    fn variablePhi(self: *Builder, b: BlockId, index: u32, edges: []const Edge) Error!ValueId {
        const sample = self.f.values.items[edges[0].defs[index]];
        const result = try self.newValue(.val, .unknown);
        const held = &self.f.values.items[result];
        held.phi_block = b;
        held.slot = sample.slot;
        held.variable = sample.variable;
        var phi: ir.Phi = .{ .result = result };
        for (edges) |e| try phi.incoming.append(self.arena, .{ .pred = e.pred, .value = e.defs[index], .point = e.point });
        try self.f.blocks.items[b].phis.append(self.arena, phi);
        return result;
    }

    fn snapshot(self: *Builder) Error![]ValueId {
        return self.arena.dupe(ValueId, self.defs.items);
    }

    fn restore(self: *Builder, defs: []const ValueId) void {
        for (self.defs.items, 0..) |*current, i| current.* = if (i < defs.len) defs[i] else NONE;
    }

    fn addEdge(self: *Builder, target: BlockId, carried: ValueId, at: Point) Error!void {
        const gop = try self.edges.getOrPut(self.arena, target);
        if (!gop.found_existing) gop.value_ptr.* = .empty;
        try gop.value_ptr.append(self.arena, .{ .pred = self.cur, .defs = try self.snapshot(), .value = carried, .point = at });
    }

    /// End the current block with a jump to `target`, carrying `carried`
    /// to the join's phi when it is not NONE.
    fn jumpTo(self: *Builder, target: BlockId, carried: ?Operand, exit: bool) Error!void {
        const at = if (carried) |c| c.point else self.point();
        if (self.f.blocks.items[target].order != NONE) {
            for (self.loop_phis.get(target) orelse &.{}) |lp| {
                const phi = &self.f.blocks.items[target].phis.items[lp.phi];
                try phi.incoming.append(self.arena, .{ .pred = self.cur, .value = self.defs.items[lp.index], .point = at });
            }
        } else {
            try self.addEdge(target, if (carried) |c| c.value else NONE, at);
        }
        _ = try self.add(.{ .op = .jump, .targets = .{ target, NONE }, .exit = exit });
    }

    /// End the current block with `inst`, which goes to either of its
    /// two targets.
    fn branchTo(self: *Builder, inst: ir.Inst) Error!void {
        const at = self.point();
        try self.addEdge(inst.targets[0], NONE, at);
        try self.addEdge(inst.targets[1], NONE, at);
        _ = try self.add(inst);
    }

    /// Note that a raise from what follows lands at `target`.
    fn raiseEdge(self: *Builder, target: BlockId) Error!void {
        try self.addEdge(target, NONE, self.point());
    }

    // --- slots and variables ---

    fn allocSlot(self: *Builder, name: Value) Error!u32 {
        try self.f.slot_names.append(self.arena, name);
        return @intCast(self.f.slot_names.items.len - 1);
    }

    fn hiddenSlot(self: *Builder) Error!u32 {
        return self.allocSlot(.{ .raw = 0 });
    }

    fn slotFor(self: *Builder, target: Target) Error!u32 {
        return switch (target) {
            .lexical => |v| self.allocSlot(v.sym),
            .special => self.hiddenSlot(),
        };
    }

    /// Whether `v` is kept as values, not in its slot.
    fn isValues(self: *Builder, v: *const Var) bool {
        return v.owner == self.lambda and !v.boxed() and !self.slot_mode.contains(@constCast(v));
    }

    fn setDef(self: *Builder, v: *Var, d: ValueId) Error!void {
        const gop = try self.var_index.getOrPut(self.arena, v);
        if (!gop.found_existing) {
            gop.value_ptr.* = @intCast(self.defs.items.len);
            try self.defs.append(self.arena, NONE);
            try self.indexed.append(self.arena, v);
        }
        self.defs.items[gop.value_ptr.*] = d;
        const held = &self.f.values.items[d];
        held.variable = v;
        held.slot = v.slot;
    }

    fn currentValue(self: *Builder, v: *Var) ValueId {
        return self.defs.items[self.var_index.get(v).?];
    }

    /// A variable the compiler makes for the value a slot holds where
    /// two paths that store it meet.
    fn slotVar(self: *Builder, slot: u32) Error!*Var {
        const v = try self.arena.create(Var);
        v.* = .{ .sym = .{ .raw = 0 }, .owner = self.lambda, .slot = slot };
        return v;
    }

    /// `x`, kept in `slot`.
    fn copyTo(self: *Builder, slot: u32, x: Operand) Error!ValueId {
        const t = self.typeOf(x.value);
        const d = try self.unary(.copy, x, .val, t);
        self.f.values.items[d].slot = slot;
        return d;
    }

    fn assignSlotVar(self: *Builder, v: *Var, x: Operand) Error!void {
        try self.setDef(v, try self.copyTo(v.slot, x));
    }

    fn readVar(self: *Builder, v: *Var) Error!ValueId {
        if (v.owner != self.lambda) {
            const op: ir.Op = if (v.boxed()) .load_closed_cell else .load_closed;
            return self.addValue(.{ .op = op, .a = self.lambda.closedIndex(v) }, .val, v.known);
        }
        if (v.boxed()) return self.addValue(.{ .op = .load_cell, .a = v.slot }, .val, v.known);
        if (!self.isValues(v)) return self.addValue(.{ .op = .load_slot, .a = v.slot }, .val, v.known);
        return self.currentValue(v);
    }

    /// Assign `x` to `v`, and give back its new value when `want` asks.
    fn writeVar(self: *Builder, v: *Var, x: Operand, want: bool) Error!ValueId {
        if (v.owner != self.lambda) {
            std.debug.assert(v.boxed());
            const c = self.lambda.closedIndex(v);
            _ = try self.add(.{ .op = .store_closed_cell, .a = c, .operands = try self.operands(&.{x}) });
            if (!want) return NONE;
            return self.addValue(.{ .op = .load_closed_cell, .a = c }, .val, v.known);
        }
        if (!self.isValues(v)) {
            const store: ir.Op = if (v.boxed()) .store_cell else .store_slot;
            const load: ir.Op = if (v.boxed()) .load_cell else .load_slot;
            _ = try self.add(.{ .op = store, .a = v.slot, .operands = try self.operands(&.{x}) });
            if (!want) return NONE;
            return self.addValue(.{ .op = load, .a = v.slot }, .val, v.known);
        }
        const d = try self.unary(.copy, x, .val, Type.meet(v.known, self.typeOf(x.value)));
        try self.setDef(v, d);
        return d;
    }

    /// What a closure made here holds for `v`: its cell when it has one.
    fn loadRaw(self: *Builder, v: *Var) Error!ValueId {
        if (v.owner != self.lambda) return self.addValue(.{ .op = .load_closed, .a = self.lambda.closedIndex(v) }, .val, .unknown);
        if (!self.isValues(v)) return self.addValue(.{ .op = .load_slot, .a = v.slot }, .val, .unknown);
        return self.currentValue(v);
    }

    fn checkVar(self: *Builder, v: *const Var, x: Operand) Error!Operand {
        if (!v.check) return x;
        const t = Type.meet(convert.specType(v.declared), self.typeOf(x.value));
        return self.operand(try self.addValue(.{ .op = .check_type, .k = v.declared, .operands = try self.operands(&.{x}) }, .val, t));
    }

    /// Bind `target` to `x`. Returns whether a dynamic binding was made.
    fn bindTop(self: *Builder, target: Target, x: Operand) Error!bool {
        switch (target) {
            .lexical => |v| {
                const checked = try self.checkVar(v, x);
                v.slot = try self.allocSlot(v.sym);
                if (!self.isValues(v)) {
                    _ = try self.add(.{ .op = .store_slot, .a = v.slot, .operands = try self.operands(&.{checked}) });
                    if (v.boxed()) _ = try self.add(.{ .op = .make_cell, .a = v.slot });
                } else {
                    const d = try self.unary(.copy, checked, .val, Type.meet(v.known, self.typeOf(checked.value)));
                    try self.setDef(v, d);
                }
                return false;
            },
            .special => |sym| {
                _ = try self.add(.{ .op = .bind_special, .k = sym, .operands = try self.operands(&.{x}) });
                return true;
            },
        }
    }

    /// Bind `target` to `x`, the value `slot` holds. A lexical variable
    /// takes the slot over.
    fn bindFromSlot(self: *Builder, target: Target, slot: u32, x: ValueId) Error!bool {
        switch (target) {
            .lexical => |v| {
                v.slot = slot;
                self.f.slot_names.items[slot] = v.sym;
                if (v.check) _ = try self.addValue(.{ .op = .check_type, .k = v.declared, .operands = try self.operands(&.{self.operand(x)}) }, .val, convert.specType(v.declared));
                if (v.boxed()) {
                    _ = try self.add(.{ .op = .make_cell, .a = slot });
                } else if (self.isValues(v)) {
                    try self.setDef(v, x);
                    const held = &self.f.values.items[x];
                    held.type = Type.meet(v.known, held.type);
                }
                return false;
            },
            .special => |sym| {
                _ = try self.add(.{ .op = .bind_special, .k = sym, .operands = try self.operands(&.{self.operand(x)}) });
                return true;
            },
        }
    }

    // --- forms ---

    fn constant(self: *Builder, k: Value) Error!ValueId {
        const t: Type = if (k.isFixnum())
            .{ .fixnum = .{ .lo = k.toFixnum(), .hi = k.toFixnum() } }
        else if (k.isSingleFloat())
            .single_float
        else
            .unknown;
        return self.addValue(.{ .op = .@"const", .k = k }, .val, t);
    }

    /// Send `v`, one value, where `ctx` wants it.
    fn finishSingle(self: *Builder, v: ValueId, ctx: Ctx, start: Point) Error!ValueId {
        switch (ctx) {
            .effect => return NONE,
            .single => return v,
            .multiple => return self.unary(.to_mv, self.operand(v), .mv, .unknown),
            .tail => {
                try self.terminate(.{ .op = .@"return", .operands = try self.operands(&.{self.operand(v)}) }, start);
                return NONE;
            },
        }
    }

    /// Send `m`, the values register, where `ctx` wants it.
    fn finishMultiple(self: *Builder, m: ValueId, ctx: Ctx, start: Point) Error!ValueId {
        switch (ctx) {
            .effect => return NONE,
            .multiple => return m,
            .single => return self.unary(.mv_primary, self.operand(m), .val, .unknown),
            .tail => {
                try self.terminate(.{ .op = .return_mv, .operands = try self.operands(&.{self.operand(m)}) }, start);
                return NONE;
            },
        }
    }

    /// The result of a form that never returns, for the code after it,
    /// which nothing reaches.
    fn deadResult(self: *Builder, ctx: Ctx) Error!ValueId {
        return switch (ctx) {
            .single => self.constant(value.NIL),
            .multiple => self.addValue(.{ .op = .values }, .mv, .unknown),
            else => NONE,
        };
    }

    /// The context the body of a form that binds or establishes
    /// something runs in.
    fn inside(ctx: Ctx) Ctx {
        return if (ctx == .tail) .multiple else ctx;
    }

    fn leaveInside(self: *Builder, m: ValueId, ctx: Ctx, start: Point) Error!ValueId {
        if (ctx != .tail) return m;
        try self.terminate(.{ .op = .return_mv, .operands = try self.operands(&.{self.operand(m)}) }, start);
        return NONE;
    }

    fn modeFor(self: *const Builder, ctx: Ctx) bytecode.Mode {
        return switch (ctx) {
            .effect, .single => .single,
            .multiple => .multiple,
            .tail => if (self.lambda.policy.debug == 3) .multiple else .tail,
        };
    }

    fn call(self: *Builder, inst: ir.Inst, ctx: Ctx, t: Type, start: Point) Error!ValueId {
        var held = inst;
        held.mode = self.modeFor(ctx);
        if (held.mode == .tail) {
            try self.terminate(held, start);
            return NONE;
        }
        const r = try self.addValue(held, if (held.mode == .multiple) .mv else .val, t);
        return switch (ctx) {
            .effect => NONE,
            .single, .multiple => r,
            .tail => self.finishMultiple(r, .tail, start),
        };
    }

    fn compileArgs(self: *Builder, list: *std.ArrayListUnmanaged(Operand), args: []const *Node) Error!void {
        for (args) |arg| try list.append(self.arena, self.operand(try self.compile(arg, .single)));
    }

    fn compile(self: *Builder, n: *Node, ctx: Ctx) Error!ValueId {
        const start = self.point();
        switch (n.*) {
            .constant => |k| {
                if (ctx == .effect) return NONE;
                return self.finishSingle(try self.constant(k), ctx, start);
            },
            .local_ref => |v| {
                if (ctx == .effect) return NONE;
                return self.finishSingle(try self.readVar(v), ctx, start);
            },
            .the_ => |t| {
                if (!t.check) return self.compile(t.form, ctx);
                const x = self.operand(try self.compile(t.form, .single));
                const checked = try self.addValue(.{ .op = .check_type, .k = t.spec, .operands = try self.operands(&.{x}) }, .val, self.nodeType(n));
                return self.finishSingle(checked, ctx, start);
            },
            .local_set => |set| {
                const x = self.operand(try self.compile(set.value, .single));
                const checked = try self.checkVar(set.v, x);
                const result = try self.writeVar(set.v, checked, ctx != .effect);
                if (ctx == .effect) return NONE;
                return self.finishSingle(result, ctx, start);
            },
            .global_ref => |sym| {
                const v = try self.addValue(.{ .op = .load_global, .k = sym }, .val, .unknown);
                return self.finishSingle(v, ctx, start);
            },
            .global_set => |set| {
                const x = self.operand(try self.compile(set.value, .single));
                _ = try self.add(.{ .op = .store_global, .k = set.sym, .operands = try self.operands(&.{x}) });
                if (ctx == .effect) return NONE;
                const v = try self.addValue(.{ .op = .load_global, .k = set.sym }, .val, .unknown);
                return self.finishSingle(v, ctx, start);
            },
            .function_ref => |sym| {
                const v = try self.addValue(.{ .op = .load_function, .k = sym }, .val, .unknown);
                return self.finishSingle(v, ctx, start);
            },
            .call_global => |c| {
                var list: std.ArrayListUnmanaged(Operand) = .empty;
                try self.compileArgs(&list, c.args);
                return self.call(.{ .op = .call_global, .k = c.sym, .operands = list.items, .form = c.form }, ctx, self.nodeType(n), start);
            },
            .call => |c| {
                var list: std.ArrayListUnmanaged(Operand) = .empty;
                try list.append(self.arena, self.operand(try self.compile(c.callee, .single)));
                try self.compileArgs(&list, c.args);
                return self.call(.{ .op = .call, .operands = list.items, .form = c.form }, ctx, .unknown, start);
            },
            .apply => |c| {
                var list: std.ArrayListUnmanaged(Operand) = .empty;
                try list.append(self.arena, self.operand(try self.compile(c.callee, .single)));
                try self.compileArgs(&list, c.args);
                return self.call(.{ .op = .apply, .operands = list.items }, ctx, .unknown, start);
            },
            .primitive => return self.finishSingle(try self.primitive(n, false), ctx, start),
            .if_ => |branch| {
                const condition = self.operand(try self.compileTest(branch.test_form));
                const then_block = try self.newBlock();
                const else_block = try self.newBlock();
                try self.branchTo(.{ .op = .branch, .operands = try self.operands(&.{condition}), .targets = .{ then_block, else_block } });
                const join: BlockId = if (ctx == .tail) NONE else try self.newBlock();
                _ = try self.startBlock(then_block, .none, false);
                const then_value = try self.compile(branch.then, ctx);
                if (ctx != .tail) try self.jumpTo(join, if (ctx == .single or ctx == .multiple) self.operand(then_value) else null, false);
                _ = try self.startBlock(else_block, .none, false);
                const else_value = try self.compile(branch.otherwise, ctx);
                if (ctx == .tail) return NONE;
                try self.jumpTo(join, if (ctx == .single or ctx == .multiple) self.operand(else_value) else null, false);
                return self.startBlock(join, joinFor(ctx), false);
            },
            .progn => |forms| {
                if (forms.len == 0) {
                    if (ctx == .effect) return NONE;
                    return self.finishSingle(try self.constant(value.NIL), ctx, start);
                }
                for (forms[0 .. forms.len - 1]) |form| _ = try self.compile(form, .effect);
                return self.compile(forms[forms.len - 1], ctx);
            },
            .let => |let| return self.compileLet(let.sequential, let.bindings, let.body, ctx, start),
            .lambda => |l| return self.finishSingle(try self.makeClosure(l), ctx, start),
            .local_functions => |lf| return self.compileLocalFunctions(lf.recursive, lf.vars, lf.lambdas, lf.body, ctx),
            .block => |b| return self.compileBlock(b, ctx, start),
            .return_from => |r| return self.compileReturnFrom(r.block, r.value, r.exit, ctx, start),
            .tagbody => |t| return self.compileTagbody(t, ctx, start),
            .go => |g| return self.compileGo(g.tagbody, g.index, g.exit, ctx, start),
            .catch_ => |c| {
                const tag = self.operand(try self.compile(c.tag, .single));
                const inner = inside(ctx);
                const land = try self.newBlock();
                const join = try self.newBlock();
                _ = try self.add(.{ .op = .enter_catch, .operands = try self.operands(&.{tag}), .targets = .{ land, NONE }, .b = self.level });
                try self.raiseEdge(land);
                const body = try self.withHandler(c.body, inner);
                _ = try self.add(.{ .op = .leave });
                const carries = inner == .single or inner == .multiple;
                try self.jumpTo(join, if (carries) self.operand(body) else null, false);
                _ = try self.startBlock(land, .none, false);
                const landed = try self.addValue(.{ .op = .landing }, .mv, .unknown);
                const from_landing: ValueId = switch (inner) {
                    .single => try self.unary(.mv_primary, self.operand(landed), .val, .unknown),
                    .multiple => landed,
                    else => NONE,
                };
                try self.jumpTo(join, if (carries) self.operand(from_landing) else null, false);
                const result = try self.startBlock(join, joinFor(inner), false);
                return self.leaveInside(result, ctx, start);
            },
            .throw => |t| {
                const tag = self.operand(try self.compile(t.tag, .single));
                const m = self.operand(try self.compile(t.value, .multiple));
                try self.terminate(.{ .op = .throw, .operands = try self.operands(&.{ tag, m }) }, start);
                return self.deadResult(ctx);
            },
            .unwind_protect => |u| {
                const inner = inside(ctx);
                const cleanup = try self.newBlock();
                _ = try self.add(.{ .op = .enter_cleanup, .targets = .{ cleanup, NONE }, .b = self.level });
                try self.raiseEdge(cleanup);
                const m = self.operand(try self.withHandler(u.protected, .multiple));
                _ = try self.add(.{ .op = .leave });
                const saved = self.operand(try self.unary(.save_mv, m, .saved, .unknown));
                const normal = self.operand(try self.unary(.pending_normal, saved, .pending, .unknown));
                try self.jumpTo(cleanup, normal, false);
                const pending = try self.startBlock(cleanup, .pending, false);
                try self.scopes.append(self.arena, .unknown_depth);
                _ = try self.compile(u.cleanup, .effect);
                _ = self.scopes.pop();
                const values = try self.unary(.end_cleanup, self.operand(pending), .mv, .unknown);
                return self.leaveInside(try self.finishMultiple(values, inner, start), ctx, start);
            },
            .errors => |e| {
                const inner = inside(ctx);
                const fail = try self.newBlock();
                const join = try self.newBlock();
                _ = try self.add(.{ .op = .enter_errors, .targets = .{ fail, NONE }, .a = @backingInt(e.kind), .b = self.level });
                try self.raiseEdge(fail);
                var body = self.operand(try self.withHandler(e.body, .multiple));
                _ = try self.add(.{ .op = .leave });
                if (e.kind == .catch_error) body = self.operand(try self.unary(.errors_ok, body, .mv, .unknown));
                try self.jumpTo(join, body, false);
                _ = try self.startBlock(fail, .none, false);
                const landed = self.operand(try self.addValue(.{ .op = .landing }, .mv, .unknown));
                try self.jumpTo(join, landed, false);
                const values = try self.startBlock(join, .mv, false);
                return self.leaveInside(try self.finishMultiple(values, inner, start), ctx, start);
            },
            .values => |forms| {
                var list: std.ArrayListUnmanaged(Operand) = .empty;
                try self.compileArgs(&list, forms);
                const m = try self.addValue(.{ .op = .values, .operands = list.items }, .mv, .unknown);
                return self.finishMultiple(m, ctx, start);
            },
            .values_list => |form| {
                const x = self.operand(try self.compile(form, .single));
                return self.finishMultiple(try self.unary(.values_list, x, .mv, .unknown), ctx, start);
            },
            .mv_list => |form| {
                const m = self.operand(try self.compile(form, .multiple));
                return self.finishSingle(try self.unary(.mv_list, m, .val, .unknown), ctx, start);
            },
            .mv_call => |c| {
                const callee = self.operand(try self.compile(c.callee, .single));
                const counter = try self.hiddenSlot();
                var spread = try self.addValue(.{ .op = .spread_start, .a = counter }, .spread, .unknown);
                try self.scopes.append(self.arena, .unknown_depth);
                for (c.args) |arg| {
                    const s = self.operand(spread);
                    const m = self.operand(try self.compile(arg, .multiple));
                    spread = try self.addValue(.{ .op = .spread, .a = counter, .operands = try self.operands(&.{ s, m }) }, .spread, .unknown);
                }
                _ = self.scopes.pop();
                const s = self.operand(spread);
                return self.call(.{ .op = .call_spread, .a = counter, .operands = try self.operands(&.{ callee, s }) }, ctx, .unknown, start);
            },
            .mv_prog1 => |m| {
                const first = self.operand(try self.compile(m.first, .multiple));
                const saved = self.operand(try self.unary(.save_mv, first, .saved, .unknown));
                try self.scopes.append(self.arena, .unknown_depth);
                _ = try self.compile(m.rest, .effect);
                _ = self.scopes.pop();
                return self.finishMultiple(try self.unary(.restore_mv, saved, .mv, .unknown), ctx, start);
            },
            .mv_bind => |m| {
                const values = self.operand(try self.compile(m.form, .multiple));
                const results = try self.arena.alloc(Operand, m.targets.len);
                for (results, 0..) |*r, j| r.* = self.operand(try self.addValue(.{ .op = .mv_ref, .a = @intCast(j), .operands = try self.operands(&.{values}) }, .val, .unknown));
                var specials: u32 = 0;
                var i = m.targets.len;
                while (i > 0) {
                    i -= 1;
                    if (try self.bindTop(m.targets[i], results[i])) specials += 1;
                }
                return self.bodyWithSpecials(m.body, specials, ctx, start);
            },
            .progv => |p| {
                const symbols = self.operand(try self.compile(p.symbols, .single));
                const values = self.operand(try self.compile(p.values, .single));
                const saved = try self.hiddenSlot();
                _ = try self.add(.{ .op = .save_dynamic, .a = saved });
                _ = try self.add(.{ .op = .progv_bind, .operands = try self.operands(&.{ symbols, values }) });
                try self.scopes.append(self.arena, .special);
                const result = try self.compile(p.body, inside(ctx));
                _ = self.scopes.pop();
                _ = try self.add(.{ .op = .restore_dynamic, .a = saved });
                return self.leaveInside(result, ctx, start);
            },
            .destructure => |d| {
                const x = self.operand(try self.compile(d.value, .single));
                const list = try self.hiddenSlot();
                _ = try self.add(.{ .op = .store_slot, .a = list, .operands = try self.operands(&.{x}) });
                const scope_mark = self.scopes.items.len;
                var specials: u32 = 0;
                try self.pattern(d.pattern, list, &specials);
                self.scopes.shrinkRetainingCapacity(scope_mark);
                return self.bodyWithSpecials(d.body, specials, ctx, start);
            },
            .interpret => |form| {
                const m = try self.addValue(.{ .op = .interpret, .k = form }, .mv, .unknown);
                return self.finishMultiple(m, ctx, start);
            },
            .define_function => |d| {
                const closure = self.operand(try self.makeClosure(d.lambda));
                _ = try self.add(.{ .op = .store_function, .k = d.sym, .operands = try self.operands(&.{closure}) });
                if (d.expansion.raw != 0) {
                    const sym = self.operand(try self.constant(d.sym));
                    const expansion = self.operand(try self.constant(d.expansion));
                    const put = try self.ev.interner.intern("%PUT-INLINE-EXPANSION");
                    _ = try self.call(.{ .op = .call_global, .k = put, .operands = try self.operands(&.{ sym, expansion }) }, .effect, .unknown, start);
                }
                if (ctx == .effect) return NONE;
                return self.finishSingle(try self.constant(d.result), ctx, start);
            },
            .define_variable => |d| {
                _ = try self.add(.{ .op = .proclaim, .k = d.sym, .a = 0 });
                if (d.init) |init| {
                    var done: BlockId = NONE;
                    if (d.kind == .defvar) {
                        done = try self.newBlock();
                        const unbound = try self.newBlock();
                        try self.branchTo(.{ .op = .branch_bound, .k = d.sym, .targets = .{ done, unbound } });
                        _ = try self.startBlock(unbound, .none, false);
                    }
                    const x = self.operand(try self.compile(init, .single));
                    _ = try self.add(.{ .op = .store_global, .k = d.sym, .operands = try self.operands(&.{x}) });
                    if (d.kind == .defconstant) _ = try self.add(.{ .op = .proclaim, .k = d.sym, .a = 1 });
                    if (done != NONE) {
                        try self.jumpTo(done, null, false);
                        _ = try self.startBlock(done, .none, false);
                    }
                }
                if (ctx == .effect) return NONE;
                return self.finishSingle(try self.constant(d.sym), ctx, start);
            },
        }
    }

    fn joinFor(ctx: Ctx) JoinValue {
        return switch (ctx) {
            .single => .val,
            .multiple => .mv,
            else => .none,
        };
    }

    /// The value an `if` tests: a comparison's condition as it is, and
    /// anything else as one value.
    fn compileTest(self: *Builder, n: *Node) Error!ValueId {
        if (n.* == .primitive and ir.primitiveRepr(ir.primitiveOp(n.primitive.op)) == .bool) return self.primitive(n, true);
        return self.compile(n, .single);
    }

    fn primitive(self: *Builder, n: *Node, as_condition: bool) Error!ValueId {
        const prim = n.primitive;
        const op = ir.primitiveOp(prim.op);
        const floats = ir.isSingleFloatOp(op);
        var list: std.ArrayListUnmanaged(Operand) = .empty;
        for (prim.args) |arg| {
            if (floats and arg.* == .constant) {
                const k = try self.addValue(.{ .op = .const_sf, .k = arg.constant }, .sf, .single_float);
                try list.append(self.arena, self.operand(k));
                continue;
            }
            var x = self.operand(try self.compile(arg, .single));
            if (floats) x = self.operand(try self.unary(.unbox_sf, x, .sf, .single_float));
            try list.append(self.arena, x);
        }
        const repr = ir.primitiveRepr(op);
        const result = try self.addValue(.{ .op = op, .operands = list.items }, repr, self.nodeType(n));
        return switch (repr) {
            .sf => self.unary(.box_sf, self.operand(result), .val, .single_float),
            .bool => if (as_condition) result else self.unary(.box_bool, self.operand(result), .val, .unknown),
            else => result,
        };
    }

    fn withHandler(self: *Builder, body: *Node, ctx: Ctx) Error!ValueId {
        self.level += 1;
        try self.scopes.append(self.arena, .handler);
        const result = try self.compile(body, ctx);
        _ = self.scopes.pop();
        self.level -= 1;
        return result;
    }

    fn bodyWithSpecials(self: *Builder, body: *Node, specials: u32, ctx: Ctx, start: Point) Error!ValueId {
        if (specials == 0) return self.compile(body, ctx);
        try self.scopes.append(self.arena, .special);
        const result = try self.compile(body, inside(ctx));
        _ = self.scopes.pop();
        if (ctx == .tail) return self.leaveInside(result, ctx, start);
        _ = try self.add(.{ .op = .unbind, .a = specials });
        return result;
    }

    fn compileLet(self: *Builder, sequential: bool, bindings: []convert.Binding, body: *Node, ctx: Ctx, start: Point) Error!ValueId {
        var specials: u32 = 0;
        const scope_mark = self.scopes.items.len;
        if (sequential) {
            for (bindings) |b| {
                const x = self.operand(try self.compile(b.init, .single));
                if (try self.bindTop(b.target, x)) {
                    if (specials == 0) try self.scopes.append(self.arena, .special);
                    specials += 1;
                }
            }
        } else {
            const inits = try self.arena.alloc(Operand, bindings.len);
            for (bindings, inits) |b, *x| x.* = self.operand(try self.compile(b.init, .single));
            var i = bindings.len;
            while (i > 0) {
                i -= 1;
                if (try self.bindTop(bindings[i].target, inits[i])) specials += 1;
            }
        }
        self.scopes.shrinkRetainingCapacity(scope_mark);
        return self.bodyWithSpecials(body, specials, ctx, start);
    }

    fn makeClosure(self: *Builder, l: *Lambda) Error!ValueId {
        const child = try build(self.ev, self.arena, l, self.types);
        var list: std.ArrayListUnmanaged(Operand) = .empty;
        for (l.captures.items) |v| try list.append(self.arena, self.operand(try self.loadRaw(v)));
        return self.addValue(.{ .op = .make_closure, .child = child, .operands = list.items }, .val, .unknown);
    }

    fn compileLocalFunctions(self: *Builder, recursive: bool, vars: []*Var, lambdas: []*Lambda, body: *Node, ctx: Ctx) Error!ValueId {
        if (recursive) {
            for (vars) |v| {
                v.slot = try self.allocSlot(v.sym);
                if (v.boxed()) {
                    const nil = self.operand(try self.constant(value.NIL));
                    _ = try self.add(.{ .op = .store_slot, .a = v.slot, .operands = try self.operands(&.{nil}) });
                    _ = try self.add(.{ .op = .make_cell, .a = v.slot });
                }
            }
            for (vars, lambdas) |v, l| {
                const closure = self.operand(try self.makeClosure(l));
                _ = try self.writeVar(v, closure, false);
            }
        } else {
            const closures = try self.arena.alloc(Operand, lambdas.len);
            for (lambdas, closures) |l, *c| c.* = self.operand(try self.makeClosure(l));
            var i = vars.len;
            while (i > 0) {
                i -= 1;
                _ = try self.bindTop(.{ .lexical = vars[i] }, closures[i]);
            }
        }
        for (vars) |v| try self.f.function_slots.append(self.arena, v.slot);
        return self.compile(body, ctx);
    }

    fn stateSlot(self: *Builder, needed: bool) Error!?u32 {
        if (!needed) return null;
        const slot = try self.hiddenSlot();
        _ = try self.hiddenSlot();
        _ = try self.add(.{ .op = .save_state, .a = slot });
        return slot;
    }

    fn compileBlock(self: *Builder, b: *convert.Block, ctx: Ctx, start: Point) Error!ValueId {
        const state_slot = try self.stateSlot(b.needs_state);
        if (!b.dynamic) {
            const end: BlockId = if (ctx == .tail) NONE else try self.newBlock();
            try self.scopes.append(self.arena, .{ .block = .{ .block = b, .ctx = ctx, .level = self.level, .end = end, .state_slot = state_slot, .tail = ctx == .tail } });
            const body = try self.compile(b.body, ctx);
            _ = self.scopes.pop();
            if (ctx == .tail) return NONE;
            try self.jumpTo(end, if (ctx == .single or ctx == .multiple) self.operand(body) else null, false);
            return self.startBlock(end, joinFor(ctx), false);
        }
        const inner = inside(ctx);
        const id = b.id_var.?;
        id.slot = try self.hiddenSlot();
        try self.slot_mode.put(self.arena, id, {});
        const land = try self.newBlock();
        const end = try self.newBlock();
        _ = try self.add(.{ .op = .enter_block, .a = id.slot, .targets = .{ land, NONE }, .b = self.level });
        try self.raiseEdge(land);
        try self.scopes.append(self.arena, .{ .block = .{ .block = b, .ctx = inner, .level = self.level, .end = end, .state_slot = state_slot, .tail = false } });
        self.level += 1;
        const body = try self.compile(b.body, inner);
        self.level -= 1;
        _ = self.scopes.pop();
        _ = try self.add(.{ .op = .leave });
        const carries = inner == .single or inner == .multiple;
        try self.jumpTo(end, if (carries) self.operand(body) else null, false);
        _ = try self.startBlock(land, .none, false);
        const landed = try self.addValue(.{ .op = .landing }, .mv, .unknown);
        const from_landing: ValueId = switch (inner) {
            .single => try self.unary(.mv_primary, self.operand(landed), .val, .unknown),
            .multiple => landed,
            else => NONE,
        };
        try self.jumpTo(end, if (carries) self.operand(from_landing) else null, false);
        const result = try self.startBlock(end, joinFor(inner), false);
        return self.leaveInside(result, ctx, start);
    }

    /// Whether anything between here and the scope at `index` changes
    /// the stack depth or the dynamic state on the way out.
    fn crossesState(self: *const Builder, index: usize) bool {
        for (self.scopes.items[index + 1 ..]) |scope| {
            switch (scope) {
                .handler, .special, .unknown_depth => return true,
                .block => |b| if (b.block.dynamic) return true,
                .tagbody => |t| if (t.tagbody.dynamic) return true,
            }
        }
        return false;
    }

    fn findScope(self: *const Builder, comptime kind: std.meta.Tag(Scope), ptr: *const anyopaque) usize {
        var i = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            const scope = self.scopes.items[i];
            if (scope != kind) continue;
            const held: *const anyopaque = switch (kind) {
                .block => scope.block.block,
                .tagbody => scope.tagbody.tagbody,
                else => unreachable,
            };
            if (held == ptr) return i;
        }
        unreachable;
    }

    fn compileReturnFrom(self: *Builder, b: *convert.Block, form: *Node, exit: convert.Exit, ctx: Ctx, start: Point) Error!ValueId {
        if (exit == .dynamic) {
            const m = self.operand(try self.compile(form, .multiple));
            const id = self.operand(try self.loadRaw(b.id_var.?));
            try self.terminate(.{ .op = .return_from, .operands = try self.operands(&.{ id, m }) }, start);
            return self.deadResult(ctx);
        }
        const index = self.findScope(.block, b);
        const scope = self.scopes.items[index].block;
        const crosses = self.crossesState(index);
        if (scope.tail and !crosses) {
            _ = try self.compile(form, .tail);
            return self.deadResult(ctx);
        }
        const carried = self.operand(try self.compile(form, inside(scope.ctx)));
        if (crosses) {
            const keep: u32 = if (scope.ctx == .single) 1 else 0;
            _ = try self.add(.{ .op = .unwind, .a = scope.level, .b = scope.state_slot.?, .c = keep });
        }
        if (scope.tail) {
            try self.terminate(.{ .op = .return_mv, .operands = try self.operands(&.{carried}) }, start);
        } else {
            const carries = scope.ctx == .single or scope.ctx == .multiple;
            try self.jumpTo(scope.end, if (carries) carried else null, true);
            const b2 = try self.newBlock();
            self.f.blocks.items[b2].continues = start;
            _ = try self.startBlock(b2, .none, false);
        }
        return self.deadResult(ctx);
    }

    fn compileTagbody(self: *Builder, t: *convert.Tagbody, ctx: Ctx, start: Point) Error!ValueId {
        const state_slot = try self.stateSlot(t.needs_state);
        const blocks = try self.arena.alloc(BlockId, t.tag_count);
        for (blocks) |*b| b.* = try self.newBlock();
        if (t.dynamic) {
            const id = t.id_var.?;
            id.slot = try self.hiddenSlot();
            try self.slot_mode.put(self.arena, id, {});
            _ = try self.add(.{ .op = .enter_tagbody, .a = id.slot, .table = blocks, .b = self.level });
            for (blocks) |b| try self.raiseEdge(b);
            self.level += 1;
        }
        try self.scopes.append(self.arena, .{ .tagbody = .{ .tagbody = t, .level = self.level, .blocks = blocks, .state_slot = state_slot } });
        for (t.items) |item| switch (item) {
            .tag => |i| {
                try self.jumpTo(blocks[i], null, false);
                _ = try self.startBlock(blocks[i], .none, true);
            },
            .form => |form| _ = try self.compile(form, .effect),
        };
        _ = self.scopes.pop();
        if (t.dynamic) {
            self.level -= 1;
            _ = try self.add(.{ .op = .leave });
        }
        if (ctx == .effect) return NONE;
        return self.finishSingle(try self.constant(value.NIL), ctx, start);
    }

    fn compileGo(self: *Builder, t: *convert.Tagbody, index: u32, exit: convert.Exit, ctx: Ctx, start: Point) Error!ValueId {
        if (exit == .dynamic) {
            const id = self.operand(try self.loadRaw(t.id_var.?));
            try self.terminate(.{ .op = .go, .a = index, .operands = try self.operands(&.{id}) }, start);
            return self.deadResult(ctx);
        }
        const scope_index = self.findScope(.tagbody, t);
        const scope = self.scopes.items[scope_index].tagbody;
        if (self.crossesState(scope_index)) {
            _ = try self.add(.{ .op = .unwind, .a = scope.level, .b = scope.state_slot.?, .c = 0 });
        }
        try self.jumpTo(scope.blocks[index], null, true);
        const b = try self.newBlock();
        self.f.blocks.items[b].continues = start;
        _ = try self.startBlock(b, .none, false);
        return self.deadResult(ctx);
    }

    // --- destructuring ---

    fn noteSpecial(self: *Builder, made: bool, specials: *u32) Error!void {
        if (!made) return;
        if (specials.* == 0) try self.scopes.append(self.arena, .special);
        specials.* += 1;
    }

    fn patternSlot(self: *Builder, target: convert.PatternTarget) Error!u32 {
        return switch (target) {
            .target => |t| self.slotFor(t),
            else => self.hiddenSlot(),
        };
    }

    fn bindPatternFromSlot(self: *Builder, target: convert.PatternTarget, slot: u32, x: ValueId, specials: *u32) Error!void {
        switch (target) {
            .target => |t| try self.noteSpecial(try self.bindFromSlot(t, slot, x), specials),
            .nested => |p| try self.pattern(p, slot, specials),
            .empty => _ = try self.add(.{ .op = .check_end, .a = slot }),
        }
    }

    fn bindPatternTop(self: *Builder, target: convert.PatternTarget, x: Operand, specials: *u32) Error!void {
        const slot = try self.patternSlot(target);
        const held = try self.copyTo(slot, x);
        try self.bindPatternFromSlot(target, slot, held, specials);
    }

    /// A choice between a value given and a default, kept in `slot`,
    /// with an optional supplied-p slot. `branch` ends the block that
    /// makes the choice, and `given` makes the value in the block where
    /// it was given.
    const Choice = struct {
        slot_var: *Var,
        supplied_var: ?*Var,
        missing: BlockId,
        given: BlockId,
        done: BlockId,
    };

    fn startChoice(self: *Builder, slot: u32, supplied_slot: ?u32) Error!Choice {
        return .{
            .slot_var = try self.slotVar(slot),
            .supplied_var = if (supplied_slot) |s| try self.slotVar(s) else null,
            .missing = try self.newBlock(),
            .given = try self.newBlock(),
            .done = try self.newBlock(),
        };
    }

    fn noteSupplied(self: *Builder, choice: Choice, supplied: bool) Error!void {
        const v = choice.supplied_var orelse return;
        try self.assignSlotVar(v, self.operand(try self.constant(if (supplied) value.T else value.NIL)));
    }

    /// The default's block: the default, then the join.
    fn missingPath(self: *Builder, choice: Choice, init: *Node) Error!void {
        try self.assignSlotVar(choice.slot_var, self.operand(try self.compile(init, .single)));
        try self.noteSupplied(choice, false);
        try self.jumpTo(choice.done, null, false);
    }

    fn givenPath(self: *Builder, choice: Choice) Error!void {
        try self.noteSupplied(choice, true);
        try self.jumpTo(choice.done, null, false);
    }

    /// Bind `p` against the list in `list`, which is used up as the
    /// pattern is walked.
    fn pattern(self: *Builder, p: *convert.Pattern, list: u32, specials: *u32) Error!void {
        if (p.whole) |whole| {
            const x = self.operand(try self.addValue(.{ .op = .load_slot, .a = list }, .val, .unknown));
            try self.bindPatternTop(whole, x, specials);
        }
        for (p.required) |target| {
            const x = self.operand(try self.addValue(.{ .op = .pop_list, .a = list }, .val, .unknown));
            try self.bindPatternTop(target, x, specials);
        }
        for (p.optional) |opt| {
            const slot = try self.patternSlot(opt.target);
            const supplied_slot: ?u32 = if (opt.supplied) |s| try self.slotFor(s) else null;
            const choice = try self.startChoice(slot, supplied_slot);
            try self.branchTo(.{ .op = .branch_atom, .a = list, .targets = .{ choice.missing, choice.given } });
            _ = try self.startBlock(choice.given, .none, false);
            const popped = self.operand(try self.addValue(.{ .op = .pop_list, .a = list }, .val, .unknown));
            try self.assignSlotVar(choice.slot_var, popped);
            try self.givenPath(choice);
            _ = try self.startBlock(choice.missing, .none, false);
            try self.missingPath(choice, opt.init);
            _ = try self.startBlock(choice.done, .none, false);
            try self.bindPatternFromSlot(opt.target, slot, self.currentValue(choice.slot_var), specials);
            if (opt.supplied) |s| try self.noteSpecial(try self.bindFromSlot(s, supplied_slot.?, self.currentValue(choice.supplied_var.?)), specials);
        }
        if (p.rest) |rest| {
            const slot = try self.patternSlot(rest);
            const x = self.operand(try self.addValue(.{ .op = .load_slot, .a = list }, .val, .unknown));
            const held = try self.copyTo(slot, x);
            try self.bindPatternFromSlot(rest, slot, held, specials);
        }
        if (p.has_key) {
            _ = try self.add(.{ .op = .check_list_keys, .k = try self.keywordVector(p.keys), .a = list, .b = @intFromBool(p.allow_other_keys) });
            for (p.keys) |key| {
                const slot = try self.patternSlot(key.target);
                const supplied_slot: ?u32 = if (key.supplied) |s| try self.slotFor(s) else null;
                const choice = try self.startChoice(slot, supplied_slot);
                const found = try self.addValue(.{ .op = .list_key, .k = key.keyword, .a = list }, .val, .unknown);
                self.f.values.items[found].slot = slot;
                try self.setDef(choice.slot_var, found);
                try self.branchTo(.{ .op = .branch_unbound, .operands = try self.operands(&.{self.operand(found)}), .targets = .{ choice.missing, choice.given } });
                _ = try self.startBlock(choice.missing, .none, false);
                try self.missingPath(choice, key.init);
                _ = try self.startBlock(choice.given, .none, false);
                try self.givenPath(choice);
                _ = try self.startBlock(choice.done, .none, false);
                try self.bindPatternFromSlot(key.target, slot, self.currentValue(choice.slot_var), specials);
                if (key.supplied) |s| try self.noteSpecial(try self.bindFromSlot(s, supplied_slot.?, self.currentValue(choice.supplied_var.?)), specials);
            }
        } else if (p.rest == null) {
            _ = try self.add(.{ .op = .check_end, .a = list });
        }
        for (p.aux) |a| {
            const x = self.operand(try self.compile(a.init, .single));
            try self.noteSpecial(try self.bindTop(a.target, x), specials);
        }
    }

    fn keywordVector(self: *Builder, keys: anytype) Error!Value {
        var held = self.ev.heap.protect();
        defer held.close();
        for (keys) |key| try held.push(key.keyword);
        const vector = try self.ev.heap.allocVector(held.items());
        try self.ev.pin(vector);
        return vector;
    }

    // --- the function's own lambda list ---

    fn prologue(self: *Builder, l: *Lambda) Error!u32 {
        var specials: u32 = 0;
        for (l.required, 0..) |target, i| {
            _ = try self.allocSlot(.{ .raw = 0 });
            const p = try self.param(@intCast(i));
            if (try self.bindFromSlot(target, @intCast(i), p)) specials += 1;
        }
        const required: u32 = @intCast(l.required.len);
        for (l.optional) |_| _ = try self.allocSlot(.{ .raw = 0 });
        for (l.optional, 0..) |opt, j| {
            const position: u32 = required + @as(u32, @intCast(j));
            const supplied_slot: ?u32 = if (opt.supplied) |s| try self.slotFor(s) else null;
            const choice = try self.startChoice(position, supplied_slot);
            const p = try self.param(position);
            try self.setDef(choice.slot_var, p);
            try self.branchTo(.{ .op = .branch_unbound, .operands = try self.operands(&.{self.operand(p)}), .targets = .{ choice.missing, choice.given } });
            _ = try self.startBlock(choice.missing, .none, false);
            try self.missingPath(choice, opt.init);
            _ = try self.startBlock(choice.given, .none, false);
            try self.givenPath(choice);
            _ = try self.startBlock(choice.done, .none, false);
            if (try self.bindFromSlot(opt.target, position, self.currentValue(choice.slot_var))) specials += 1;
            if (opt.supplied) |s| {
                if (try self.bindFromSlot(s, supplied_slot.?, self.currentValue(choice.supplied_var.?))) specials += 1;
            }
        }
        if (l.rest) |rest| {
            const slot = try self.slotFor(rest);
            const r = try self.addValue(.{ .op = .rest_arg, .a = slot }, .val, .unknown);
            self.f.values.items[r].slot = slot;
            if (try self.bindFromSlot(rest, slot, r)) specials += 1;
        }
        if (l.has_key) {
            _ = try self.add(.{ .op = .check_keys, .k = try self.keywordVector(l.keys), .a = @intFromBool(l.allow_other_keys) });
            for (l.keys) |key| {
                const slot = try self.slotFor(key.target);
                const supplied_slot: ?u32 = if (key.supplied) |s| try self.slotFor(s) else null;
                const choice = try self.startChoice(slot, supplied_slot);
                const found = try self.addValue(.{ .op = .key_arg, .k = key.keyword }, .val, .unknown);
                self.f.values.items[found].slot = slot;
                try self.setDef(choice.slot_var, found);
                try self.branchTo(.{ .op = .branch_unbound, .operands = try self.operands(&.{self.operand(found)}), .targets = .{ choice.missing, choice.given } });
                _ = try self.startBlock(choice.missing, .none, false);
                try self.missingPath(choice, key.init);
                _ = try self.startBlock(choice.given, .none, false);
                try self.givenPath(choice);
                _ = try self.startBlock(choice.done, .none, false);
                if (try self.bindFromSlot(key.target, slot, self.currentValue(choice.slot_var))) specials += 1;
                if (key.supplied) |s| {
                    if (try self.bindFromSlot(s, supplied_slot.?, self.currentValue(choice.supplied_var.?))) specials += 1;
                }
            }
        }
        for (l.aux) |a| {
            const x = self.operand(try self.compile(a.init, .single));
            if (try self.bindTop(a.target, x)) specials += 1;
        }
        return specials;
    }

    fn param(self: *Builder, p: u32) Error!ValueId {
        const v = try self.addValue(.{ .op = .param, .a = p }, .val, .unknown);
        self.f.values.items[v].slot = p;
        return v;
    }

    // --- which variables are kept as values ---

    /// Find the variables assigned inside a form that a raise can leave
    /// early, where the binding is outside it: those are kept in their
    /// slots, where the code a raise lands at reads them.
    fn scanLambda(self: *Builder, l: *Lambda) Error!void {
        for (l.optional) |o| try self.scan(o.init, 0);
        for (l.keys) |k| try self.scan(k.init, 0);
        for (l.aux) |a| try self.scan(a.init, 0);
        try self.scan(l.body, 0);
    }

    fn noteBinding(self: *Builder, target: Target, depth: u32) Error!void {
        switch (target) {
            .lexical => |v| try self.bind_depth.put(self.arena, v, depth),
            .special => {},
        }
    }

    fn notePatternBindings(self: *Builder, p: *const convert.Pattern, depth: u32) Error!void {
        const targets = .{ p.whole, p.rest };
        inline for (targets) |maybe| if (maybe) |t| try self.notePatternTarget(t, depth);
        for (p.required) |t| try self.notePatternTarget(t, depth);
        for (p.optional) |o| {
            try self.notePatternTarget(o.target, depth);
            if (o.supplied) |s| try self.noteBinding(s, depth);
            try self.scan(o.init, depth);
        }
        for (p.keys) |k| {
            try self.notePatternTarget(k.target, depth);
            if (k.supplied) |s| try self.noteBinding(s, depth);
            try self.scan(k.init, depth);
        }
        for (p.aux) |a| {
            try self.noteBinding(a.target, depth);
            try self.scan(a.init, depth);
        }
    }

    fn notePatternTarget(self: *Builder, t: convert.PatternTarget, depth: u32) Error!void {
        switch (t) {
            .target => |target| try self.noteBinding(target, depth),
            .nested => |p| try self.notePatternBindings(p, depth),
            .empty => {},
        }
    }

    fn scan(self: *Builder, n: *Node, depth: u32) Error!void {
        switch (n.*) {
            .local_set => |set| {
                if (set.v.owner == self.lambda and depth > (self.bind_depth.get(set.v) orelse 0)) try self.slot_mode.put(self.arena, set.v, {});
                try self.scan(set.value, depth);
            },
            .let => |let| {
                for (let.bindings) |b| {
                    try self.scan(b.init, depth);
                    try self.noteBinding(b.target, depth);
                }
                try self.scan(let.body, depth);
            },
            .mv_bind => |m| {
                try self.scan(m.form, depth);
                for (m.targets) |t| try self.noteBinding(t, depth);
                try self.scan(m.body, depth);
            },
            .destructure => |d| {
                try self.scan(d.value, depth);
                try self.notePatternBindings(d.pattern, depth);
                try self.scan(d.body, depth);
            },
            .local_functions => |lf| {
                for (lf.vars) |v| try self.bind_depth.put(self.arena, v, depth);
                try self.scan(lf.body, depth);
            },
            .catch_ => |c| {
                try self.scan(c.tag, depth);
                try self.scan(c.body, depth + 1);
            },
            .unwind_protect => |u| {
                try self.scan(u.protected, depth + 1);
                try self.scan(u.cleanup, depth);
            },
            .errors => |e| try self.scan(e.body, depth + 1),
            .block => |b| try self.scan(b.body, if (b.dynamic) depth + 1 else depth),
            .tagbody => |t| {
                const inner = if (t.dynamic) depth + 1 else depth;
                for (t.items) |item| switch (item) {
                    .form => |form| try self.scan(form, inner),
                    .tag => {},
                };
            },
            else => {
                var children: std.ArrayListUnmanaged(*Node) = .empty;
                try collectChildren(n, &children, self.arena);
                for (children.items) |child| try self.scan(child, depth);
            },
        }
    }

    // --- after building ---

    fn finish(self: *Builder) Error!void {
        const f = self.f;
        for (f.insts.items) |*inst| {
            for (inst.operands) |*o| self.resolvePoint(&o.point);
        }
        for (f.blocks.items) |*block| {
            if (block.continues) |*c| self.resolvePoint(c);
            for (block.phis.items) |*phi| {
                for (phi.incoming.items) |*in| self.resolvePoint(&in.point);
            }
        }
        for (f.blocks.items) |*block| {
            for (block.phis.items) |*phi| {
                const result = &f.values.items[phi.result];
                if (!result.repr.isWord()) continue;
                if (result.variable) |v| {
                    if (v.declared.raw != 0) {
                        result.type = convert.specType(v.declared);
                        continue;
                    }
                }
                var t: ?Type = null;
                for (phi.incoming.items) |in| {
                    const pred_order = f.blocks.items[in.pred].order;
                    if (pred_order == NONE or pred_order >= block.order) {
                        t = .unknown;
                        break;
                    }
                    const incoming = f.values.items[in.value].type;
                    t = if (t) |so_far| Type.join(so_far, incoming) else incoming;
                }
                result.type = t orelse .unknown;
            }
        }
    }

    fn resolvePoint(self: *Builder, p: *Point) void {
        p.before = self.f.blocks.items[p.block].insts.items[p.index];
    }
};

/// The forms directly inside `n` that are compiled as part of its
/// function, for a form `scan` has no case of its own for.
fn collectChildren(n: *Node, out: *std.ArrayListUnmanaged(*Node), arena: std.mem.Allocator) Error!void {
    switch (n.*) {
        .constant, .local_ref, .global_ref, .function_ref, .interpret, .go, .lambda, .define_function => {},
        .global_set => |s| try out.append(arena, s.value),
        .call_global => |c| try out.appendSlice(arena, c.args),
        .call => |c| {
            try out.append(arena, c.callee);
            try out.appendSlice(arena, c.args);
        },
        .apply => |c| {
            try out.append(arena, c.callee);
            try out.appendSlice(arena, c.args);
        },
        .primitive => |p| try out.appendSlice(arena, p.args),
        .if_ => |b| try out.appendSlice(arena, &.{ b.test_form, b.then, b.otherwise }),
        .progn => |forms| try out.appendSlice(arena, forms),
        .return_from => |r| try out.append(arena, r.value),
        .throw => |t| try out.appendSlice(arena, &.{ t.tag, t.value }),
        .values => |forms| try out.appendSlice(arena, forms),
        .values_list, .mv_list => |form| try out.append(arena, form),
        .mv_call => |c| {
            try out.append(arena, c.callee);
            try out.appendSlice(arena, c.args);
        },
        .mv_prog1 => |m| try out.appendSlice(arena, &.{ m.first, m.rest }),
        .progv => |p| try out.appendSlice(arena, &.{ p.symbols, p.values, p.body }),
        .the_ => |t| try out.append(arena, t.form),
        .define_variable => |d| if (d.init) |init| try out.append(arena, init),
        .local_set, .let, .local_functions, .block, .tagbody, .catch_, .unwind_protect, .errors, .mv_bind, .destructure => unreachable,
    }
}
