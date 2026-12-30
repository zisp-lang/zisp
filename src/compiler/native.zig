//! Machine code for a function, made from its IR when the backend
//! handles every form in it. The VM calls it with the function's frame
//! set up as for bytecode; it calls other native functions directly and
//! everything else through the runtime entries in the context record.

const std = @import("std");
const builtin = @import("builtin");
const value = @import("../runtime/value.zig");
const heap = @import("../runtime/heap.zig");
const symbol_mod = @import("../runtime/symbol.zig");
const function = @import("../eval/function.zig");
const ir = @import("ir.zig");
const interrupt = @import("../runtime/interrupt.zig");
const bytecode = @import("bytecode.zig");
const executable_memory = @import("executable_memory.zig");
const native_aarch64 = @import("native_aarch64.zig");
const native_x86_64 = @import("native_x86_64.zig");

const Value = value.Value;
const Allocator = std.mem.Allocator;
const NONE = ir.NONE;
const ValueId = ir.ValueId;
const BlockId = ir.BlockId;

/// What native code reads and writes of the machine it runs in.
pub const Context = extern struct {
    /// The highest VM stack address a frame may reach.
    limit: usize,
    /// The lowest machine stack address native code may reach.
    floor: usize,
    /// The error a status of `failed` stands for, as `@intFromError`.
    err: u64,
    nil: Value,
    t: Value,
    fallback: usize,
    call: usize,
    primary: usize,
    retarget: usize,
    vm: *anyopaque,
    ev: *anyopaque,
    /// The frame the VM entered native code with, as a slot address.
    entry: usize,
    /// The machine frame pointer and the frame of the native function
    /// that made the latest runtime call.
    fp: usize = 0,
    frame: usize = 0,
    /// The heap's `gc.ConsWindow`, which native code makes conses from.
    cons_window: usize,
};

/// A native function's value, and what `status` says it is.
pub const Result = extern struct { value: u64, status: u64 };

pub const Status = struct {
    /// `value` is the one value returned.
    pub const one: u64 = 0;
    /// The values are in the evaluator's values register.
    pub const multiple: u64 = 1;
    /// An error or a non-local exit is in flight, held in `Context.err`.
    pub const failed: u64 = 2;
};

/// `fn (context, frame slot 0, machine code) Result`: run machine code
/// from the VM, with the registers it keeps for the whole run loaded.
pub const Enter = *const fn (*Context, [*]Value, usize) callconv(.c) Result;

/// How the host enters machine code, when it has a backend.
pub const enter: ?Enter = switch (builtin.cpu.arch) {
    .aarch64 => @ptrCast(&native_aarch64.enter),
    .x86_64 => @ptrCast(&native_x86_64.enter),
    else => null,
};

/// `fn (context, fallback, arguments, count) Result`.
pub const FallbackFn = *const fn (*Context, u64, [*]Value, u64) callconv(.c) Result;
/// `fn (context, symbol, arguments, count, multiple) Result`.
pub const CallFn = *const fn (*Context, u64, [*]Value, u64, u64) callconv(.c) Result;
/// `fn (context) Result`: the primary value of the values register.
pub const PrimaryFn = *const fn (*Context) callconv(.c) Result;
/// `fn (context, function, count) Result`: a tail call from the frame the
/// VM entered native code with is about to run `function` there, with
/// `count` arguments.
pub const RetargetFn = *const fn (*Context, u64, u64) callconv(.c) Result;

/// The standard functions a primitive's slow path calls, numbered as the
/// VM numbers them.
pub const Fallback = enum(u8) { add, sub, less, greater, less_equal, greater_equal, num_equal, inc, dec, car, cdr, mul, cons, check_type, symbol_value, symbol_function, interrupt, catch_enter, catch_leave, catch_land, throw };

pub const stack_exhausted: u64 = @intFromError(error.StackExhausted);

/// The host's machine frame layout, for walking native frames.
pub const host_frame = switch (builtin.cpu.arch) {
    .aarch64 => native_aarch64,
    else => native_x86_64,
};

/// The address of machine code for `f`, whose bytecode is `code`, or 0
/// when the target has no backend or `f` holds a form the backend does
/// not handle.
pub fn compile(arena: Allocator, f: *ir.Function, code: *const bytecode.Code) !?Loaded {
    if (!executable_memory.supported) return null;
    const made = try machineCode(builtin.cpu.arch, arena, f, code) orelse return null;
    const region = executable_memory.load(made.bytes) catch return null;
    return .{ .address = @intFromPtr(region.bytes.ptr), .len = made.bytes.len, .sites = made.sites, .relocs = made.relocs };
}

/// Identifies the machine code this build makes and the runtime it
/// expects. Saved machine code is loaded only by a build with the same
/// key, and 0 marks code saved without any.
pub const saved_key: u32 = blk: {
    @setEvalBranchQuota(10_000_000);
    var hash = std.hash.Fnv1a_32.init();
    hash.update(@tagName(builtin.cpu.arch));
    hash.update(@embedFile("native.zig"));
    hash.update(@embedFile("native_aarch64.zig"));
    hash.update(@embedFile("native_x86_64.zig"));
    for ([_]u64{ @sizeOf(Context), offsets.function_entry, offsets.function_arity, offsets.heap_tag, offsets.function_type, stack_exhausted }) |n| {
        hash.update(std.mem.asBytes(&n));
    }
    break :blk hash.final() | 1;
};

/// Put this session's addresses in the words of `bytes` that `relocs`
/// name, for code whose constants are in `constants`.
pub fn relocate(bytes: []u8, relocs: []const Reloc, constants: []const Value) error{InvalidReloc}!void {
    for (relocs) |reloc| {
        if (@as(usize, reloc.at) + 8 > bytes.len) return error.InvalidReloc;
        const operand: Value = .{ .raw = reloc.operand };
        if (reloc.kind.namesSymbol() and !operand.isSymbol()) return error.InvalidReloc;
        const word: u64 = switch (reloc.kind) {
            .symbol => reloc.operand,
            .cell => @intFromPtr(&symbol_mod.symbol(operand).function_cell),
            .value_cell => @intFromPtr(&symbol_mod.symbol(operand).value_cell),
            .interrupt_flag => interrupt.flagAddress(),
            .constant => if (reloc.operand < constants.len) @intFromPtr(&constants[@intCast(reloc.operand)]) else return error.InvalidReloc,
            _ => return error.InvalidReloc,
        };
        std.mem.writeInt(u64, bytes[reloc.at..][0..8], word, .little);
    }
}

/// Load machine code saved under `key`, with its symbols in `relocs`
/// already this session's, or return null when this build cannot run
/// it.
pub fn loadSaved(allocator: Allocator, key: u32, bytes: []const u8, relocs: []const Reloc, constants: []const Value) !?usize {
    if (!executable_memory.supported or key != saved_key) return null;
    const copy = try allocator.dupe(u8, bytes);
    defer allocator.free(copy);
    relocate(copy, relocs, constants) catch return null;
    const region = executable_memory.load(copy) catch return null;
    return @intFromPtr(region.bytes.ptr);
}

/// A call to a global function that returns to `offset` in the code,
/// written as `form`, whose callee's frame starts `frame` slots into the
/// caller's.
pub const Site = struct { offset: u32, form: Value, frame: u32 };

pub const Reloc = bytecode.NativeReloc;

/// A word of this session the code holds, which `relocate` puts back
/// in code saved by another session.
pub const Ref = struct { kind: Reloc.Kind, operand: u64, bits: u64 };

pub const MachineCode = struct { bytes: []const u8, sites: []const Site, relocs: []const Reloc };

pub const Loaded = struct { address: usize, len: usize, sites: []const Site, relocs: []const Reloc };

/// The labels of a tail call's detour through `retarget`, out of line.
pub const Retarget = struct { entered: u32, replaced: u32 };

/// Machine code for `f` on `arch`, which need not be the host's, or
/// null when there is no backend for `arch` or `f` holds a form the
/// backend does not handle.
pub fn machineCode(arch: std.Target.Cpu.Arch, arena: Allocator, f: *ir.Function, code: *const bytecode.Code) !?MachineCode {
    return switch (arch) {
        .aarch64 => try lower(native_aarch64.Assembler, arena, f, code),
        .x86_64 => try lower(native_x86_64.Assembler, arena, f, code),
        else => null,
    };
}

fn lower(comptime A: type, arena: Allocator, f: *ir.Function, code: *const bytecode.Code) !?MachineCode {
    var plan = try Plan.make(arena, f, code, A.pool.len) orelse return null;
    return try Lowering(A).run(&plan);
}

/// Where a value is kept: in a register of the allocation pool, in a
/// frame slot, or nowhere, for a value nothing reads.
pub const Loc = union(enum) {
    none,
    reg: u8,
    slot: u32,

    fn eql(a: Loc, b: Loc) bool {
        return switch (a) {
            .none => b == .none,
            .reg => |r| b == .reg and b.reg == r,
            .slot => |s| b == .slot and b.slot == s,
        };
    }
};

/// Registers the lowering names besides the pool: three scratch
/// registers no value is kept in, and the register a call returns its
/// value in.
pub const t0: u8 = 200;
pub const t1: u8 = 201;
pub const t2: u8 = 202;
pub const result_reg: u8 = 203;

pub const Cond = enum {
    eq,
    ne,
    lt,
    ge,
    gt,
    le,

    pub fn invert(self: Cond) Cond {
        return switch (self) {
            .eq => .ne,
            .ne => .eq,
            .lt => .ge,
            .ge => .lt,
            .gt => .le,
            .le => .gt,
        };
    }
};

pub const Arith = enum { add, sub, mul };

/// The most frame slots a function's code may use, which keeps every
/// slot offset within one instruction's reach on both targets.
const MAX_SLOTS = 500;

/// How a block's `branch` tests its condition: a compare fused into it,
/// or a test of a value against nil.
const BranchPlan = struct {
    compare: ?*ir.Inst = null,
    value: ValueId = NONE,
    invert: bool = false,
};

/// The analysis a lowering is made from: which blocks run in which
/// order, where each value is kept, and which instructions are emitted
/// as part of their block's branch.
const Plan = struct {
    arena: Allocator,
    f: *ir.Function,
    code: *const bytecode.Code,
    order: []BlockId,
    /// Each block's place in `order`, or NONE.
    place: []u32,
    pos: []u32,
    block_start: []u32,
    block_end: []u32,
    start: []u32,
    end: []u32,
    loc: []Loc,
    home: []u32,
    fused: []bool,
    branch: []BranchPlan,
    /// The blocks that start by checking the stacks and filling the
    /// frame's slots with nil, when the entry block leaves that to them.
    setup_at: []bool,
    setup_deferred: bool = false,
    /// Whether the blocks before the setup run without a machine frame,
    /// and which blocks those are.
    frameless: bool = false,
    before_setup: []bool,
    /// Where each block a later block jumps back to tests for an
    /// interrupt, or NONE.
    check_at: []u32,
    calls: std.ArrayListUnmanaged(u32) = .empty,
    /// The `enter_catch` whose catch each instruction's failures go to,
    /// or NONE, and the one in force where each block starts.
    handler: []u32,
    block_handler: []u32,
    /// The frame slot each `enter_catch` keeps its catch's id in.
    catch_slot: []u32,
    /// The `mv_primary`s that read the values a catch landed with.
    landed: []bool,
    positional: u32,
    frame_slots: u32 = 0,
    out_slots: u32 = 2,
    pool_size: u8,

    fn make(arena: Allocator, f: *ir.Function, code: *const bytecode.Code, pool_size: u8) !?Plan {
        const reachable = try f.reachable(arena);
        var order: std.ArrayListUnmanaged(BlockId) = .empty;
        const place = try arena.alloc(u32, f.blocks.items.len);
        @memset(place, NONE);
        for (f.layout.items) |b| {
            if (!reachable[b]) continue;
            place[b] = @intCast(order.items.len);
            try order.append(arena, b);
        }
        var plan: Plan = .{
            .arena = arena,
            .f = f,
            .code = code,
            .order = order.items,
            .place = place,
            .pos = try filled(arena, f.insts.items.len, NONE),
            .block_start = try filled(arena, f.blocks.items.len, NONE),
            .block_end = try filled(arena, f.blocks.items.len, NONE),
            .start = try filled(arena, f.values.items.len, NONE),
            .end = try filled(arena, f.values.items.len, 0),
            .loc = try arena.alloc(Loc, f.values.items.len),
            .home = try filled(arena, f.values.items.len, NONE),
            .fused = try arena.alloc(bool, f.insts.items.len),
            .branch = try arena.alloc(BranchPlan, f.blocks.items.len),
            .setup_at = try arena.alloc(bool, f.blocks.items.len),
            .check_at = try filled(arena, f.blocks.items.len, NONE),
            .before_setup = try arena.alloc(bool, f.blocks.items.len),
            .handler = try filled(arena, f.insts.items.len, NONE),
            .block_handler = try filled(arena, f.blocks.items.len, NONE),
            .catch_slot = try filled(arena, f.insts.items.len, NONE),
            .landed = try arena.alloc(bool, f.insts.items.len),
            .positional = code.positional(),
            .pool_size = pool_size,
        };
        @memset(plan.loc, .none);
        @memset(plan.fused, false);
        @memset(plan.landed, false);
        @memset(plan.branch, .{});
        @memset(plan.setup_at, false);
        @memset(plan.before_setup, false);
        if (!try plan.handled()) return null;
        try plan.placeHandlers();
        try plan.fuseBranches();
        try plan.number();
        try plan.computeIntervals();
        try plan.allocate();
        try plan.placeSetup();
        if (plan.frame_slots + plan.out_slots > MAX_SLOTS) return null;
        return plan;
    }

    fn filled(arena: Allocator, n: usize, with: u32) ![]u32 {
        const out = try arena.alloc(u32, n);
        @memset(out, with);
        return out;
    }

    fn resolved(self: *const Plan, operand: ir.Operand) ValueId {
        return self.f.resolve(operand.value);
    }

    /// Whether the backend handles every instruction that can run.
    fn handled(self: *Plan) !bool {
        const f = self.f;
        const uses = try ir.countUses(f, self.arena);
        for (self.order) |b| {
            for (f.blocks.items[b].phis.items) |phi| {
                if (!wordRepr(f.values.items[phi.result].repr)) return false;
            }
            for (f.blocks.items[b].insts.items) |id| {
                const inst = &f.insts.items[id];
                if (inst.erased or self.landed[id]) continue;
                switch (inst.op) {
                    .landing => {
                        self.fused[id] = true;
                        if (uses[inst.result] == 0) continue;
                        const next = self.following(b, id);
                        if (next.op != .mv_primary or self.resolved(next.operands[0]) != inst.result or uses[inst.result] != 1) return false;
                        self.landed[f.values.items[next.result].inst] = true;
                        continue;
                    },
                    .to_mv => {
                        const next = self.following(b, id);
                        if (next.op != .throw or self.resolved(next.operands[1]) != inst.result or uses[inst.result] != 1) return false;
                        self.fused[id] = true;
                        continue;
                    },
                    else => {},
                }
                if (inst.result != NONE and !wordRepr(f.values.items[inst.result].repr)) return false;
                switch (inst.op) {
                    .param => if (inst.a >= self.positional) return false,
                    .@"const" => if (constantIndex(self.code, inst.k) == null and !immediate(inst.k)) return false,
                    .copy, .box_bool, .box_sf, .unbox_sf, .save_state, .jump, .branch, .@"return" => {},
                    .const_sf => {},
                    .sf_add, .sf_sub, .sf_mul, .sf_less, .sf_greater, .sf_less_equal, .sf_greater_equal, .sf_num_equal => {},
                    .add, .sub, .mul, .inc, .dec, .less, .greater, .less_equal, .greater_equal, .num_equal, .eq, .not => {},
                    .car, .cdr, .cons, .load_global, .store_global, .load_function => {},
                    .check_type => if (constantIndex(self.code, inst.k) == null and !immediate(inst.k)) return false,
                    .fix_add, .fix_sub, .fix_mul, .fix_inc, .fix_dec => {},
                    .fix_less, .fix_greater, .fix_less_equal, .fix_greater_equal, .fix_num_equal => {},
                    .enter_catch, .leave, .throw => {},
                    .call_global => switch (inst.mode) {
                        .single, .tail => self.out_slots = @max(self.out_slots, @as(u32, @intCast(inst.operands.len)) + 1),
                        .multiple => return false,
                    },
                    .call => switch (inst.mode) {
                        .single, .tail => self.out_slots = @max(self.out_slots, @as(u32, @intCast(inst.operands.len))),
                        .multiple => return false,
                    },
                    else => return false,
                }
            }
        }
        return true;
    }

    /// The instruction after `id` in its block that is not erased.
    fn following(self: *const Plan, b: BlockId, id: ir.InstId) *ir.Inst {
        const insts = self.f.blocks.items[b].insts.items;
        var i = std.mem.indexOfScalar(ir.InstId, insts, id).? + 1;
        while (self.f.insts.items[insts[i]].erased) i += 1;
        return &self.f.insts.items[insts[i]];
    }

    /// Note which catch each instruction's failures go to. Every path
    /// reaches a block inside the same catches.
    fn placeHandlers(self: *Plan) !void {
        const f = self.f;
        const seen = try self.arena.alloc(bool, f.blocks.items.len);
        @memset(seen, false);
        var work: std.ArrayListUnmanaged(BlockId) = .empty;
        seen[self.order[0]] = true;
        try work.append(self.arena, self.order[0]);
        while (work.pop()) |b| {
            var current = self.block_handler[b];
            for (f.blocks.items[b].insts.items) |id| {
                const inst = &f.insts.items[id];
                if (inst.erased) continue;
                self.handler[id] = current;
                var to: [2]BlockId = .{ NONE, NONE };
                var state = current;
                switch (inst.op) {
                    .enter_catch => {
                        to[0] = inst.targets[0];
                        current = id;
                    },
                    .leave => {
                        current = self.handler[current];
                        self.handler[id] = current;
                    },
                    .jump, .branch => {
                        to = inst.targets;
                        state = current;
                    },
                    else => {},
                }
                for (to) |s| {
                    if (s == NONE) continue;
                    if (seen[s]) {
                        std.debug.assert(self.block_handler[s] == state);
                        continue;
                    }
                    seen[s] = true;
                    self.block_handler[s] = state;
                    try work.append(self.arena, s);
                }
            }
        }
    }

    fn wordRepr(repr: ir.Repr) bool {
        return repr == .val or repr == .bool or repr == .sf;
    }

    /// The instruction before `id` in its block that is not erased.
    fn previous(self: *const Plan, b: BlockId, id: ir.InstId) ?*ir.Inst {
        const insts = self.f.blocks.items[b].insts.items;
        var i = std.mem.indexOfScalar(ir.InstId, insts, id).?;
        while (i > 0) {
            i -= 1;
            const inst = &self.f.insts.items[insts[i]];
            if (!inst.erased) return inst;
        }
        return null;
    }

    /// Have each `branch` on a compare or a `not` just before it, whose
    /// only use it is, test the compare itself.
    fn fuseBranches(self: *Plan) !void {
        const f = self.f;
        const uses = try ir.countUses(f, self.arena);
        for (self.order) |b| {
            const insts = f.blocks.items[b].insts.items;
            const term_id = insts[insts.len - 1];
            const term = &f.insts.items[term_id];
            if (term.op != .branch) continue;
            var plan: BranchPlan = .{ .value = self.resolved(term.operands[0]) };
            var at = term_id;
            while (true) {
                const prev = self.previous(b, at) orelse break;
                if (prev.result != plan.value or uses[plan.value] != 1) break;
                if (prev.op == .not) {
                    self.fused[self.f.values.items[prev.result].inst] = true;
                    plan.invert = !plan.invert;
                    plan.value = self.resolved(prev.operands[0]);
                    at = self.f.values.items[prev.result].inst;
                    continue;
                }
                if (compareCond(prev.op) != null) {
                    self.fused[self.f.values.items[prev.result].inst] = true;
                    plan.compare = prev;
                }
                break;
            }
            self.branch[b] = plan;
        }
    }

    fn number(self: *Plan) !void {
        var successors: std.ArrayListUnmanaged(BlockId) = .empty;
        for (self.order, 0..) |b, i| {
            successors.clearRetainingCapacity();
            try self.f.successors(b, &successors, self.arena);
            for (successors.items) |s| {
                if (self.place[s] <= i) self.check_at[s] = 0;
            }
        }
        var p: u32 = 0;
        for (self.order) |b| {
            self.block_start[b] = p;
            p += 1;
            if (self.check_at[b] != NONE) {
                self.check_at[b] = p;
                p += 1;
            }
            for (self.f.blocks.items[b].insts.items) |id| {
                if (self.f.insts.items[id].erased) continue;
                self.pos[id] = p;
                p += 1;
            }
            self.block_end[b] = p - 1;
        }
    }

    fn incomingFrom(self: *const Plan, pred: BlockId, phi: ir.Phi) ?ValueId {
        for (phi.incoming.items) |in| {
            if (in.pred == pred) return self.f.resolve(in.value);
        }
        return null;
    }

    /// Live ranges, each from a value's definition to its last use,
    /// widened over every block it is live into or out of.
    fn computeIntervals(self: *Plan) !void {
        const f = self.f;
        const n = f.values.items.len;
        const blocks = f.blocks.items.len;
        const live_in = try self.arena.alloc(std.DynamicBitSetUnmanaged, blocks);
        const live_out = try self.arena.alloc(std.DynamicBitSetUnmanaged, blocks);
        const used = try self.arena.alloc(std.DynamicBitSetUnmanaged, blocks);
        const defined = try self.arena.alloc(std.DynamicBitSetUnmanaged, blocks);
        for (0..blocks) |b| {
            live_in[b] = try .initEmpty(self.arena, n);
            live_out[b] = try .initEmpty(self.arena, n);
            used[b] = try .initEmpty(self.arena, n);
            defined[b] = try .initEmpty(self.arena, n);
        }
        for (self.order) |b| {
            const block = &f.blocks.items[b];
            for (block.phis.items) |phi| {
                defined[b].set(phi.result);
                self.define(phi.result, self.block_start[b]);
            }
            for (block.insts.items) |id| {
                const inst = &f.insts.items[id];
                if (inst.erased) continue;
                for (inst.operands) |operand| {
                    const v = self.resolved(operand);
                    if (!defined[b].isSet(v)) used[b].set(v);
                    self.end[v] = @max(self.end[v], self.pos[id]);
                }
                if (inst.result != NONE) {
                    defined[b].set(inst.result);
                    self.define(inst.result, self.pos[id]);
                }
            }
        }
        var successors: std.ArrayListUnmanaged(BlockId) = .empty;
        var changed = true;
        while (changed) {
            changed = false;
            var i = self.order.len;
            while (i > 0) {
                i -= 1;
                const b = self.order[i];
                var out = try live_out[b].clone(self.arena);
                successors.clearRetainingCapacity();
                try f.successors(b, &successors, self.arena);
                for (successors.items) |s| {
                    var through = try live_in[s].clone(self.arena);
                    for (f.blocks.items[s].phis.items) |phi| through.unset(phi.result);
                    out.setUnion(through);
                    for (f.blocks.items[s].phis.items) |phi| {
                        if (self.incomingFrom(b, phi)) |v| out.set(v);
                    }
                }
                var in = try out.clone(self.arena);
                var it = defined[b].iterator(.{});
                while (it.next()) |v| in.unset(v);
                in.setUnion(used[b]);
                if (!out.eql(live_out[b]) or !in.eql(live_in[b])) changed = true;
                live_out[b] = out;
                live_in[b] = in;
            }
        }
        for (self.order) |b| {
            var it = live_in[b].iterator(.{});
            while (it.next()) |v| self.start[v] = @min(self.start[v], self.block_start[b]);
            var out = live_out[b].iterator(.{});
            while (out.next()) |v| self.end[v] = @max(self.end[v], self.block_end[b]);
        }
        for (f.insts.items, 0..) |*inst, id| {
            if (self.pos[id] != NONE and callsRuntime(inst.op) and !inst.erased) try self.calls.append(self.arena, self.pos[id]);
        }
    }

    fn define(self: *Plan, v: ValueId, at: u32) void {
        self.start[v] = @min(self.start[v], at);
        self.end[v] = @max(self.end[v], at);
    }

    fn crossesCall(self: *const Plan, v: ValueId) bool {
        for (self.calls.items) |c| {
            if (self.start[v] < c and c < self.end[v]) return true;
        }
        return false;
    }

    fn newHome(self: *Plan) u32 {
        const slot = self.positional + self.frame_slots;
        self.frame_slots += 1;
        return slot;
    }

    /// Give each value a register from the pool, by linear scan, or a
    /// frame slot when it is live across a call or the pool has run
    /// out; then a frame slot to save it in for each register value live
    /// across a slow path.
    fn allocate(self: *Plan) !void {
        const f = self.f;
        var candidates: std.ArrayListUnmanaged(ValueId) = .empty;
        for (self.order) |b| {
            for (f.blocks.items[b].phis.items) |phi| try candidates.append(self.arena, phi.result);
            for (f.blocks.items[b].insts.items) |id| {
                const inst = &f.insts.items[id];
                if (inst.erased or inst.result == NONE or self.fused[id]) continue;
                if (inst.op == .param) {
                    self.loc[inst.result] = .{ .slot = inst.a };
                    continue;
                }
                try candidates.append(self.arena, inst.result);
            }
        }
        const Order = struct {
            fn less(plan: *const Plan, a: ValueId, b: ValueId) bool {
                if (plan.start[a] != plan.start[b]) return plan.start[a] < plan.start[b];
                return a < b;
            }
        };
        std.mem.sort(ValueId, candidates.items, @as(*const Plan, self), Order.less);
        var active: std.ArrayListUnmanaged(ValueId) = .empty;
        var free = try self.arena.alloc(bool, self.pool_size);
        @memset(free, true);
        for (candidates.items) |v| {
            if (self.end[v] == self.start[v]) continue;
            var i: usize = 0;
            while (i < active.items.len) {
                const old = active.items[i];
                if (self.end[old] <= self.start[v]) {
                    free[self.loc[old].reg] = true;
                    _ = active.swapRemove(i);
                } else i += 1;
            }
            if (self.crossesCall(v)) {
                self.loc[v] = .{ .slot = self.newHome() };
                continue;
            }
            if (std.mem.indexOfScalar(bool, free, true)) |r| {
                free[r] = false;
                self.loc[v] = .{ .reg = @intCast(r) };
                try active.append(self.arena, v);
                continue;
            }
            var furthest: usize = 0;
            for (active.items, 0..) |a, j| {
                if (self.end[a] > self.end[active.items[furthest]]) furthest = j;
            }
            const victim = active.items[furthest];
            if (self.end[victim] > self.end[v]) {
                self.loc[v] = self.loc[victim];
                self.loc[victim] = .{ .slot = self.newHome() };
                active.items[furthest] = v;
            } else {
                self.loc[v] = .{ .slot = self.newHome() };
            }
        }
        for (f.insts.items, 0..) |*inst, id| {
            if (self.pos[id] == NONE or inst.erased or !hasSlowPath(f, inst)) continue;
            self.giveHomes(self.pos[id]);
        }
        for (self.order) |b| {
            if (self.check_at[b] != NONE) self.giveHomes(self.check_at[b]);
        }
        for (f.insts.items, 0..) |*inst, id| {
            if (self.pos[id] != NONE and !inst.erased and inst.op == .enter_catch) self.catch_slot[id] = self.newHome();
        }
    }

    /// A frame slot for each register value live across a slow path at
    /// `p` to be saved in.
    fn giveHomes(self: *Plan, p: u32) void {
        for (self.loc, 0..) |loc, v| {
            if (loc != .reg or self.home[v] != NONE) continue;
            if (self.start[v] < p and p < self.end[v]) self.home[v] = self.newHome();
        }
    }

    /// Whether `b` calls a function, writes a frame slot, or, outside
    /// the entry block, has a slow path.
    fn needsSetup(self: *const Plan, b: BlockId) bool {
        if (self.check_at[b] != NONE) return true;
        if (b != self.order[0]) {
            for (self.f.blocks.items[b].insts.items) |id| {
                const inst = &self.f.insts.items[id];
                if (!inst.erased and hasSlowPath(self.f, inst)) return true;
            }
        }
        for (self.f.blocks.items[b].phis.items) |phi| {
            if (self.loc[phi.result] == .slot) return true;
        }
        for (self.f.blocks.items[b].insts.items) |id| {
            const inst = &self.f.insts.items[id];
            if (inst.erased or self.fused[id]) continue;
            if (callsRuntime(inst.op)) return true;
            if (inst.result != NONE and inst.op != .param and self.loc[inst.result] == .slot) return true;
        }
        return false;
    }

    /// Leave the stack checks and the filling of slots out of the entry
    /// block when it neither calls nor writes a slot, and put them at the
    /// start of each block it goes to that leads to one that does. Each
    /// of those has to be reached from the entry alone, so it runs once.
    /// A slow path in the entry block does them itself.
    fn placeSetup(self: *Plan) !void {
        const f = self.f;
        const blocks = f.blocks.items.len;
        const leads = try self.arena.alloc(bool, blocks);
        const preds = try self.arena.alloc(u32, blocks);
        @memset(preds, 0);
        var successors: std.ArrayListUnmanaged(BlockId) = .empty;
        for (self.order) |b| {
            leads[b] = self.needsSetup(b);
            successors.clearRetainingCapacity();
            try f.successors(b, &successors, self.arena);
            for (successors.items) |s| preds[s] += 1;
        }
        var changed = true;
        while (changed) {
            changed = false;
            for (self.order) |b| {
                if (leads[b]) continue;
                successors.clearRetainingCapacity();
                try f.successors(b, &successors, self.arena);
                for (successors.items) |s| {
                    if (leads[s]) {
                        leads[b] = true;
                        changed = true;
                        break;
                    }
                }
            }
        }
        const entry = self.order[0];
        if (self.needsSetup(entry) or preds[entry] != 0) return;
        successors.clearRetainingCapacity();
        try f.successors(entry, &successors, self.arena);
        for (successors.items) |s| {
            if (leads[s] and (preds[s] != 1 or f.blocks.items[s].phis.items.len != 0)) return;
        }
        for (successors.items) |s| self.setup_at[s] = leads[s];
        self.setup_deferred = true;
        try self.placeFrame();
    }

    /// Leave the machine frame to the setup too, when no block runs both
    /// before the setup and after it.
    fn placeFrame(self: *Plan) !void {
        const f = self.f;
        const after = try self.arena.alloc(bool, f.blocks.items.len);
        @memset(after, false);
        var work: std.ArrayListUnmanaged(BlockId) = .empty;
        var successors: std.ArrayListUnmanaged(BlockId) = .empty;
        for (self.order) |b| {
            if (self.setup_at[b]) try work.append(self.arena, b);
        }
        while (work.pop()) |b| {
            if (after[b]) continue;
            after[b] = true;
            successors.clearRetainingCapacity();
            try f.successors(b, &successors, self.arena);
            try work.appendSlice(self.arena, successors.items);
        }
        try work.append(self.arena, self.order[0]);
        while (work.pop()) |b| {
            if (self.before_setup[b] or self.setup_at[b]) continue;
            if (after[b]) return;
            self.before_setup[b] = true;
            successors.clearRetainingCapacity();
            try f.successors(b, &successors, self.arena);
            try work.appendSlice(self.arena, successors.items);
        }
        self.frameless = true;
    }

    /// Whether a slow path of an instruction in `b` does the setup
    /// before it calls.
    fn stubSetsUp(self: *const Plan, b: BlockId) bool {
        return self.setup_deferred and b == self.order[0];
    }

    /// The register values a slow path at `p` has to keep.
    fn liveAcross(self: *const Plan, p: u32) ![]ValueId {
        var out: std.ArrayListUnmanaged(ValueId) = .empty;
        for (self.loc, 0..) |loc, v| {
            if (loc == .reg and self.start[v] < p and p < self.end[v]) try out.append(self.arena, @intCast(v));
        }
        return out.items;
    }
};

/// Whether an op calls a function or the runtime, which leaves no
/// register value as it was.
fn callsRuntime(op: ir.Op) bool {
    return switch (op) {
        .call, .call_global, .enter_catch, .leave, .throw => true,
        else => false,
    };
}

/// Whether `v` is a word that can be put in the code as it is: one the
/// collector never moves.
fn immediate(v: Value) bool {
    return switch (v.tag()) {
        .fixnum, .char, .special, .single_float, .symbol => true,
        else => false,
    };
}

/// The number of the constant slot of `code` holding `k`, which the
/// collector updates when it moves `k`.
fn constantIndex(code: *const bytecode.Code, k: Value) ?usize {
    for (code.constants, 0..) |c, i| {
        if (c.raw == k.raw) return i;
    }
    return null;
}

/// Whether `inst` has a slow path: an operand that is not a fixnum, or
/// a fixnum result that may overflow, which `infer.zig` has not ruled
/// out by giving the result a fixnum type.
fn hasSlowPath(f: *const ir.Function, inst: *const ir.Inst) bool {
    return switch (inst.op) {
        .add, .sub, .mul, .inc, .dec, .less, .greater, .less_equal, .greater_equal, .num_equal => true,
        .car, .cdr, .cons, .check_type, .load_global, .load_function => true,
        .fix_add, .fix_sub, .fix_mul, .fix_inc, .fix_dec => f.values.items[inst.result].type != .fixnum,
        .sf_add, .sf_sub, .sf_mul => true,
        else => false,
    };
}

/// The types a check of a value's tag decides.
const InlineType = enum { fixnum, single_float, cons, list, other };

fn inlineType(spec: Value) InlineType {
    if (!spec.isSymbol()) return .other;
    const names = [_]struct { []const u8, InlineType }{
        .{ "FIXNUM", .fixnum },
        .{ "SINGLE-FLOAT", .single_float },
        .{ "CONS", .cons },
        .{ "LIST", .list },
    };
    const sym = symbol_mod.symbol(spec);
    const home = sym.home orelse return .other;
    if (!std.mem.eql(u8, home.name, "COMMON-LISP")) return .other;
    for (names) |entry| {
        if (std.mem.eql(u8, sym.name, entry[0])) return entry[1];
    }
    return .other;
}

/// An element read or write native code does inline: `set` for a
/// write, and the bits of the vector's word holding its rank that have
/// to read as 1, which take in its element type, whether it is
/// adjustable and whether it has a fill pointer when the function needs
/// a simple vector or one of element type T.
const VectorAccess = struct { set: bool, layout: u64 };

fn vectorAccess(inst: *const ir.Inst) ?VectorAccess {
    if (inst.mode != .single) return null;
    const sym = symbol_mod.symbol(inst.k);
    const home = sym.home orelse return null;
    if (!std.mem.eql(u8, home.name, "COMMON-LISP")) return null;
    const accesses = [_]struct { []const u8, usize, VectorAccess }{
        .{ "AREF", 2, .{ .set = false, .layout = 0xffff_ffff } },
        .{ "%SET-AREF", 3, .{ .set = true, .layout = 0xff_ffff_ffff } },
        .{ "SVREF", 2, .{ .set = false, .layout = 0xff_ffff_ffff_ffff } },
        .{ "%SET-SVREF", 3, .{ .set = true, .layout = 0xff_ffff_ffff_ffff } },
    };
    for (accesses) |entry| {
        if (inst.operands.len == entry[1] and std.mem.eql(u8, sym.name, entry[0])) return entry[2];
    }
    return null;
}

fn compareCond(op: ir.Op) ?Cond {
    return switch (op) {
        .less, .fix_less => .lt,
        .greater, .fix_greater => .gt,
        .less_equal, .fix_less_equal => .le,
        .greater_equal, .fix_greater_equal => .ge,
        .num_equal, .fix_num_equal, .eq => .eq,
        else => null,
    };
}

fn floatCompareCond(op: ir.Op) Cond {
    return switch (op) {
        .sf_less => .lt,
        .sf_greater => .gt,
        .sf_less_equal => .le,
        .sf_greater_equal => .ge,
        else => .eq,
    };
}

fn fallbackOf(op: ir.Op) Fallback {
    return switch (op) {
        .add, .fix_add, .sf_add => .add,
        .sub, .fix_sub, .sf_sub => .sub,
        .mul, .fix_mul, .sf_mul => .mul,
        .inc, .fix_inc => .inc,
        .dec, .fix_dec => .dec,
        .less => .less,
        .greater => .greater,
        .less_equal => .less_equal,
        .greater_equal => .greater_equal,
        .car => .car,
        .cdr => .cdr,
        .cons => .cons,
        .check_type => .check_type,
        .load_global => .symbol_value,
        .load_function => .symbol_function,
        else => .num_equal,
    };
}

/// Whether an op checks that its operands are fixnums before its fast
/// path.
fn checksFixnums(op: ir.Op) bool {
    return switch (op) {
        .add, .sub, .mul, .inc, .dec, .less, .greater, .less_equal, .greater_equal, .num_equal => true,
        else => false,
    };
}

const Move = struct { dst: Loc, src: Loc };

/// Code a lowering puts after the function's body, reached only by a
/// branch: slow paths and the moves of a branch's taken edge.
const Stub = union(enum) {
    fallback: struct {
        label: u32,
        which: Fallback,
        operands: [2]u8,
        count: u8,
        saves: []ValueId,
        /// A constant passed after the operands, in `t1`.
        k: ?Value = null,
        /// The value it makes, and where the fast path goes on, or the
        /// edges of the branch it decides.
        dst: ValueId = NONE,
        resume_at: u32 = NONE,
        if_true: u32 = NONE,
        if_false: u32 = NONE,
        setup: bool = false,
        /// Where it goes when the standard function fails.
        fail: u32,
    },
    /// A call through the runtime, of the function in `symbol`'s cell
    /// or, with no symbol, of the function in the slot before the
    /// arguments.
    call_slow: struct { label: u32, symbol: ?Value, argc: u32, multiple: bool, done: u32 },
    retarget: struct { labels: Retarget, argc: u32, slot: u32 },
    primary: struct { label: u32, resume_at: u32, fail: u32 },
    /// What a failure inside the catch `enter_catch` made goes to: the
    /// catch's landing for a throw to it, and otherwise the next catch
    /// out or the caller.
    land: struct { label: u32, enter: ir.InstId },
    edge: struct { label: u32, from: BlockId, to: BlockId },
};

/// The lowering of a plan with the assembler `A`, which encodes the
/// operations it is made of for one target.
fn Lowering(comptime A: type) type {
    return struct {
        const Self = @This();

        plan: *Plan,
        asm_: A,
        labels: []u32,
        epilogue: u32,
        exhausted: u32,
        stubs: std.ArrayListUnmanaged(Stub) = .empty,
        sites: std.ArrayListUnmanaged(Site) = .empty,
        /// Where a failure of the instruction being lowered goes, and
        /// the stub each `enter_catch` has its failures go to.
        fail: u32 = 0,
        land_labels: []u32,

        fn run(plan: *Plan) !MachineCode {
            var self: Self = .{
                .plan = plan,
                .asm_ = A.init(plan.arena),
                .labels = try plan.arena.alloc(u32, plan.f.blocks.items.len),
                .epilogue = 0,
                .exhausted = 0,
                .land_labels = try Plan.filled(plan.arena, plan.f.insts.items.len, NONE),
            };
            for (plan.order) |b| self.labels[b] = try self.asm_.newLabel();
            self.epilogue = try self.asm_.newLabel();
            for (plan.catch_slot, 0..) |slot, id| {
                if (slot == NONE) continue;
                self.land_labels[id] = try self.asm_.newLabel();
                try self.stubs.append(plan.arena, .{ .land = .{ .label = self.land_labels[id], .enter = @intCast(id) } });
            }
            self.exhausted = try self.asm_.newLabel();
            if (!plan.frameless) try self.asm_.prologue();
            if (!plan.setup_deferred) try self.setup();
            for (plan.order, 0..) |b, i| {
                try self.asm_.bind(self.labels[b]);
                if (plan.setup_at[b]) {
                    if (plan.frameless) try self.asm_.prologue();
                    try self.setup();
                }
                if (plan.check_at[b] != NONE) {
                    self.fail = self.failLabel(plan.block_handler[b]);
                    try self.interruptCheck(plan.check_at[b]);
                }
                const next: BlockId = if (i + 1 < plan.order.len) plan.order[i + 1] else NONE;
                try self.block(b, next);
            }
            var i: usize = 0;
            while (i < self.stubs.items.len) : (i += 1) try self.stub(self.stubs.items[i]);
            try self.asm_.bind(self.exhausted);
            try self.asm_.fail(stack_exhausted);
            try self.asm_.bind(self.epilogue);
            try self.asm_.epilogue();
            const bytes = try self.asm_.finish();
            return .{ .bytes = bytes, .sites = self.sites.items, .relocs = self.asm_.relocations() };
        }

        /// Have the runtime take a waiting interrupt here, at `p`.
        fn interruptCheck(self: *Self, p: u32) !void {
            const slow = try self.asm_.newLabel();
            try self.asm_.branchInterrupt(.{ .kind = .interrupt_flag, .operand = 0, .bits = interrupt.flagAddress() }, slow);
            const resume_at = try self.asm_.newLabel();
            try self.asm_.bind(resume_at);
            try self.stubs.append(self.plan.arena, .{ .fallback = .{
                .label = slow,
                .which = .interrupt,
                .operands = .{ t1, t1 },
                .count = 0,
                .saves = try self.plan.liveAcross(p),
                .resume_at = resume_at,
                .fail = self.fail,
            } });
        }

        /// Where a failure inside the catch `catch_inst` made goes, or with no
        /// catch, the caller.
        fn failLabel(self: *const Self, catch_inst: u32) u32 {
            return if (catch_inst == NONE) self.epilogue else self.land_labels[catch_inst];
        }

        fn setup(self: *Self) !void {
            const n = self.plan.positional + self.plan.frame_slots;
            try self.asm_.setup(n, self.plan.positional, n + self.plan.out_slots, self.exhausted);
        }

        fn argSlot(self: *const Self) u32 {
            return self.plan.positional + self.plan.frame_slots;
        }

        /// A register holding `v`, loaded into `temp` from its slot.
        fn use(self: *Self, v: ValueId, temp: u8) !u8 {
            return switch (self.plan.loc[v]) {
                .reg => |r| r,
                .slot => |s| {
                    try self.asm_.loadSlot(temp, s);
                    return temp;
                },
                .none => unreachable,
            };
        }

        /// The register to compute `v` into.
        fn target(self: *const Self, v: ValueId) u8 {
            return switch (self.plan.loc[v]) {
                .reg => |r| r,
                else => t2,
            };
        }

        /// The register to compute `v` into when the computation may stop
        /// half way, leaving `x` and `y` as they were for a slow path.
        fn targetApart(self: *const Self, v: ValueId, x: u8, y: u8) u8 {
            const r = self.target(v);
            return if (r == x or r == y) t2 else r;
        }

        /// Put `v`, computed into `reg`, where it is kept.
        fn keep(self: *Self, v: ValueId, reg: u8) !void {
            switch (self.plan.loc[v]) {
                .reg => |r| try self.asm_.mov(r, reg),
                .slot => |s| try self.asm_.storeSlot(reg, s),
                .none => {},
            }
        }

        fn move(self: *Self, dst: Loc, src: Loc) !void {
            switch (dst) {
                .none => {},
                .reg => |d| switch (src) {
                    .reg => |s| try self.asm_.mov(d, s),
                    .slot => |s| try self.asm_.loadSlot(d, s),
                    .none => unreachable,
                },
                .slot => |d| switch (src) {
                    .reg => |s| try self.asm_.storeSlot(s, d),
                    .slot => |s| {
                        try self.asm_.loadSlot(t0, s);
                        try self.asm_.storeSlot(t0, d);
                    },
                    .none => unreachable,
                },
            }
        }

        /// Make every move at once: no move's destination is written
        /// before each move reading it has read it.
        fn parallelMove(self: *Self, moves: []Move) !void {
            var pending: std.ArrayListUnmanaged(Move) = .empty;
            for (moves) |m| {
                if (m.dst != .none and !m.dst.eql(m.src)) try pending.append(self.plan.arena, m);
            }
            while (pending.items.len > 0) {
                const ready = for (pending.items, 0..) |m, i| {
                    const read = for (pending.items, 0..) |other, j| {
                        if (j != i and other.src.eql(m.dst)) break true;
                    } else false;
                    if (!read) break i;
                } else null;
                if (ready) |i| {
                    try self.move(pending.items[i].dst, pending.items[i].src);
                    _ = pending.orderedRemove(i);
                    continue;
                }
                const blocked = pending.items[0].dst;
                const saved: Loc = .{ .reg = t1 };
                try self.move(saved, blocked);
                for (pending.items) |*m| {
                    if (m.src.eql(blocked)) m.src = saved;
                }
            }
        }

        fn edgeMoves(self: *Self, from: BlockId, to: BlockId) ![]Move {
            var moves: std.ArrayListUnmanaged(Move) = .empty;
            for (self.plan.f.blocks.items[to].phis.items) |phi| {
                const src = self.plan.incomingFrom(from, phi) orelse continue;
                try moves.append(self.plan.arena, .{ .dst = self.plan.loc[phi.result], .src = self.plan.loc[src] });
            }
            return moves.items;
        }

        fn block(self: *Self, b: BlockId, next: BlockId) !void {
            const f = self.plan.f;
            for (f.blocks.items[b].insts.items) |id| {
                const inst = &f.insts.items[id];
                if (inst.erased or self.plan.fused[id]) continue;
                self.fail = self.failLabel(self.plan.handler[id]);
                try self.instruction(b, next, id, inst);
            }
        }

        fn operand(self: *const Self, inst: *const ir.Inst, i: usize) ValueId {
            return self.plan.resolved(inst.operands[i]);
        }

        fn instruction(self: *Self, b: BlockId, next: BlockId, id: ir.InstId, inst: *ir.Inst) !void {
            const p = self.plan.pos[id];
            switch (inst.op) {
                .param, .save_state => {},
                .@"const", .const_sf => {
                    const r = self.target(inst.result);
                    try self.constant(r, inst.k);
                    try self.keep(inst.result, r);
                },
                .car, .cdr => {
                    const a = try self.use(self.operand(inst, 0), t0);
                    const slow = try self.asm_.newLabel();
                    try self.asm_.branchNotTag(a, @backingInt(value.Tag.cons), slow);
                    const r = self.targetApart(inst.result, a, a);
                    const untagged = -@as(i9, @backingInt(value.Tag.cons));
                    try self.asm_.loadField(r, a, if (inst.op == .car) untagged else untagged + 8);
                    try self.finishSlow(inst, p, slow, r, .{ a, a }, 1, null);
                },
                .cons => {
                    const a = try self.use(self.operand(inst, 0), t0);
                    const c = try self.use(self.operand(inst, 1), t1);
                    const slow = try self.asm_.newLabel();
                    const r = self.targetApart(inst.result, a, c);
                    try self.asm_.allocCons(r, a, c, slow);
                    try self.finishSlow(inst, p, slow, r, .{ a, c }, 2, null);
                },
                .check_type => try self.checkType(inst, p),
                .load_global, .load_function => {
                    const r = self.target(inst.result);
                    const sym = symbol_mod.symbol(inst.k);
                    const cell: Ref = if (inst.op == .load_global)
                        .{ .kind = .value_cell, .operand = inst.k.raw, .bits = @intFromPtr(&sym.value_cell) }
                    else
                        .{ .kind = .cell, .operand = inst.k.raw, .bits = @intFromPtr(&sym.function_cell) };
                    try self.asm_.loadAbs(r, cell);
                    const slow = try self.asm_.newLabel();
                    try self.asm_.branchEqImm(r, @intCast(value.SPECIAL_UNBOUND.raw), slow);
                    try self.finishSlow(inst, p, slow, r, .{ t1, t1 }, 1, inst.k);
                },
                .store_global => {
                    const a = try self.use(self.operand(inst, 0), t0);
                    const sym = symbol_mod.symbol(inst.k);
                    try self.asm_.storeAbs(a, .{ .kind = .value_cell, .operand = inst.k.raw, .bits = @intFromPtr(&sym.value_cell) });
                },
                .copy, .box_bool, .box_sf, .unbox_sf => try self.move(self.plan.loc[inst.result], self.plan.loc[self.operand(inst, 0)]),
                .add, .sub, .mul, .fix_add, .fix_sub, .fix_mul => {
                    const a = try self.use(self.operand(inst, 0), t0);
                    const c = try self.use(self.operand(inst, 1), t1);
                    const slow = try self.asm_.newLabel();
                    if (checksFixnums(inst.op)) try self.asm_.branchNotFixnum(a, c, slow);
                    const op: Arith = switch (inst.op) {
                        .add, .fix_add => .add,
                        .sub, .fix_sub => .sub,
                        else => .mul,
                    };
                    const r = self.targetApart(inst.result, a, c);
                    if (!hasSlowPath(self.plan.f, inst)) {
                        try self.asm_.arith(op, r, a, c, null);
                        return self.keep(inst.result, r);
                    }
                    try self.asm_.arith(op, r, a, c, slow);
                    try self.finishSlow(inst, p, slow, r, .{ a, c }, 2, null);
                },
                .sf_add, .sf_sub, .sf_mul => {
                    const a = try self.use(self.operand(inst, 0), t0);
                    const c = try self.use(self.operand(inst, 1), t1);
                    const slow = try self.asm_.newLabel();
                    const op: Arith = switch (inst.op) {
                        .sf_add => .add,
                        .sf_sub => .sub,
                        else => .mul,
                    };
                    const r = self.targetApart(inst.result, a, c);
                    try self.asm_.floatArith(op, r, a, c, slow);
                    try self.finishSlow(inst, p, slow, r, .{ a, c }, 2, null);
                },
                .sf_less, .sf_greater, .sf_less_equal, .sf_greater_equal, .sf_num_equal => {
                    const a = try self.use(self.operand(inst, 0), t0);
                    const c = try self.use(self.operand(inst, 1), t1);
                    const r = self.target(inst.result);
                    try self.asm_.setFloatCmp(r, floatCompareCond(inst.op), a, c);
                    try self.keep(inst.result, r);
                },
                .inc, .dec, .fix_inc, .fix_dec => {
                    const a = try self.use(self.operand(inst, 0), t0);
                    const slow = try self.asm_.newLabel();
                    if (checksFixnums(inst.op)) try self.asm_.branchNotFixnum(a, null, slow);
                    const op: Arith = if (inst.op == .inc or inst.op == .fix_inc) .add else .sub;
                    const r = self.targetApart(inst.result, a, a);
                    if (!hasSlowPath(self.plan.f, inst)) {
                        try self.asm_.arithImm(op, r, a, 8, null);
                        return self.keep(inst.result, r);
                    }
                    try self.asm_.arithImm(op, r, a, 8, slow);
                    try self.finishSlow(inst, p, slow, r, .{ a, a }, 1, null);
                },
                .less, .greater, .less_equal, .greater_equal, .num_equal, .fix_less, .fix_greater, .fix_less_equal, .fix_greater_equal, .fix_num_equal, .eq => {
                    const a = try self.use(self.operand(inst, 0), t0);
                    const c = try self.use(self.operand(inst, 1), t1);
                    const r = self.target(inst.result);
                    if (checksFixnums(inst.op)) {
                        const slow = try self.asm_.newLabel();
                        try self.asm_.branchNotFixnum(a, c, slow);
                        try self.asm_.setCmp(r, compareCond(inst.op).?, a, c);
                        try self.keep(inst.result, r);
                        const resume_at = try self.asm_.newLabel();
                        try self.asm_.bind(resume_at);
                        try self.stubs.append(self.plan.arena, .{ .fallback = .{
                            .label = slow,
                            .which = fallbackOf(inst.op),
                            .operands = .{ a, c },
                            .count = 2,
                            .saves = try self.plan.liveAcross(p),
                            .dst = inst.result,
                            .resume_at = resume_at,
                            .setup = self.plan.stubSetsUp(inst.block),
                            .fail = self.fail,
                        } });
                    } else {
                        try self.asm_.setCmp(r, compareCond(inst.op).?, a, c);
                        try self.keep(inst.result, r);
                    }
                },
                .not => {
                    const a = try self.use(self.operand(inst, 0), t0);
                    const r = self.target(inst.result);
                    try self.asm_.setNil(r, a);
                    try self.keep(inst.result, r);
                },
                .call_global => if (vectorAccess(inst)) |access| try self.inlineAccess(inst, access) else try self.callGlobal(inst),
                .call => try self.callGlobal(inst),
                .jump => {
                    const to = inst.targets[0];
                    try self.parallelMove(try self.edgeMoves(b, to));
                    if (to != next) try self.asm_.jump(self.labels[to]);
                },
                .branch => try self.branch(b, next, inst),
                .enter_catch => {
                    const slot = self.argSlot();
                    try self.asm_.storeSlot(try self.use(self.operand(inst, 0), t0), slot);
                    try self.asm_.callFallback(@backingInt(Fallback.catch_enter), 1, slot);
                    try self.asm_.branchStatus(self.fail);
                    try self.asm_.storeSlot(result_reg, self.plan.catch_slot[id]);
                },
                .leave => try self.asm_.callFallback(@backingInt(Fallback.catch_leave), 0, self.argSlot()),
                .mv_primary => try self.keep(inst.result, result_reg),
                .throw => {
                    const slot = self.argSlot();
                    const thrown = self.plan.f.defining(self.operand(inst, 1)).?;
                    try self.asm_.storeSlot(try self.use(self.operand(inst, 0), t0), slot);
                    try self.asm_.storeSlot(try self.use(self.plan.resolved(thrown.operands[0]), t0), slot + 1);
                    try self.asm_.callFallback(@backingInt(Fallback.throw), 2, slot);
                    try self.asm_.jump(self.fail);
                },
                .@"return" => {
                    const r = try self.use(self.operand(inst, 0), result_reg);
                    try self.asm_.setReturn(r);
                    if (self.plan.frameless and self.plan.before_setup[b]) {
                        try self.asm_.ret();
                    } else {
                        try self.asm_.epilogue();
                    }
                },
                else => unreachable,
            }
        }

        /// Put the constant `k` in `r`.
        fn constant(self: *Self, r: u8, k: Value) !void {
            if (k.isSymbol()) {
                try self.asm_.immRef(r, .{ .kind = .symbol, .operand = k.raw, .bits = k.raw });
            } else if (immediate(k)) {
                try self.asm_.imm(r, k.raw);
            } else {
                const index = constantIndex(self.plan.code, k).?;
                try self.asm_.loadAbs(r, .{ .kind = .constant, .operand = index, .bits = @intFromPtr(&self.plan.code.constants[index]) });
            }
        }

        /// Test a value's type inline for the types a tag tells, and
        /// have the runtime test it for the rest.
        fn checkType(self: *Self, inst: *const ir.Inst, p: u32) !void {
            const a = try self.use(self.operand(inst, 0), t0);
            const slow = try self.asm_.newLabel();
            const spec = inlineType(inst.k);
            switch (spec) {
                .fixnum => try self.asm_.branchNotFixnum(a, null, slow),
                .single_float => try self.asm_.branchNotTag(a, @backingInt(value.Tag.single_float), slow),
                .cons => try self.asm_.branchNotTag(a, @backingInt(value.Tag.cons), slow),
                .list => {
                    const listed = try self.asm_.newLabel();
                    try self.asm_.branchNil(a, true, listed);
                    try self.asm_.branchNotTag(a, @backingInt(value.Tag.cons), slow);
                    try self.asm_.bind(listed);
                },
                .other => try self.asm_.jump(slow),
            }
            if (spec != .other) try self.keep(inst.result, a);
            try self.slowPath(inst, p, slow, .{ a, t1 }, 2, inst.k);
        }

        /// Keep an arithmetic result computed into `r`, and queue the
        /// slow path that calls the standard function instead.
        fn finishSlow(self: *Self, inst: *const ir.Inst, p: u32, slow: u32, r: u8, operands: [2]u8, count: u8, k: ?Value) !void {
            try self.keep(inst.result, r);
            try self.slowPath(inst, p, slow, operands, count, k);
        }

        /// Queue the slow path at `slow` that calls the standard function
        /// for `inst` with `operands` and goes on after this point.
        fn slowPath(self: *Self, inst: *const ir.Inst, p: u32, slow: u32, operands: [2]u8, count: u8, k: ?Value) !void {
            const resume_at = try self.asm_.newLabel();
            try self.asm_.bind(resume_at);
            try self.stubs.append(self.plan.arena, .{ .fallback = .{
                .label = slow,
                .which = fallbackOf(inst.op),
                .operands = operands,
                .count = count,
                .k = k,
                .saves = try self.plan.liveAcross(p),
                .dst = inst.result,
                .resume_at = resume_at,
                .setup = self.plan.stubSetsUp(inst.block),
                .fail = self.fail,
            } });
        }

        /// Read or write a vector's element inline, calling the function
        /// when the vector or the index is not one the inline code takes.
        fn inlineAccess(self: *Self, inst: *const ir.Inst, access: VectorAccess) !void {
            const vector = try self.use(self.operand(inst, 0), t0);
            const index = try self.use(self.operand(inst, 1), t1);
            const slow = try self.asm_.newLabel();
            const done = try self.asm_.newLabel();
            if (access.set) {
                const stored = try self.use(self.operand(inst, 2), t2);
                try self.asm_.vectorSet(vector, index, stored, access.layout, slow);
                try self.keep(inst.result, stored);
            } else {
                const r = self.targetApart(inst.result, vector, index);
                try self.asm_.vectorRef(r, vector, index, access.layout, slow);
                try self.keep(inst.result, r);
            }
            try self.asm_.jump(done);
            try self.asm_.bind(slow);
            try self.callGlobal(inst);
            try self.asm_.bind(done);
        }

        /// A `call_global`, or a `call` of the function its first operand
        /// is, which goes in the slot before the arguments.
        fn callGlobal(self: *Self, inst: *const ir.Inst) !void {
            const slot = self.argSlot();
            const by_value = inst.op == .call;
            const first: u32 = if (by_value) 0 else 1;
            for (inst.operands, 0..) |_, i| {
                const r = try self.use(self.operand(inst, i), t0);
                try self.asm_.storeSlot(r, slot + first + @as(u32, @intCast(i)));
            }
            const argc: u32 = @intCast(inst.operands.len - (1 - first));
            const slow = try self.asm_.newLabel();
            const done = try self.asm_.newLabel();
            const tail = inst.mode == .tail;
            var detour: ?Retarget = null;
            if (tail) {
                detour = .{ .entered = try self.asm_.newLabel(), .replaced = try self.asm_.newLabel() };
                try self.stubs.append(self.plan.arena, .{ .retarget = .{ .labels = detour.?, .argc = argc, .slot = slot } });
            }
            if (by_value) {
                try self.asm_.callValue(try self.use(self.operand(inst, 0), t0), argc, slot, slow, detour);
            } else {
                const sym = symbol_mod.symbol(inst.k);
                try self.asm_.callGlobal(.{ .kind = .cell, .operand = inst.k.raw, .bits = @intFromPtr(&sym.function_cell) }, argc, slot, slow, detour);
            }
            if (!tail) {
                try self.sites.append(self.plan.arena, .{ .offset = self.asm_.position(), .form = inst.form, .frame = slot + 1 });
                try self.asm_.returnedFrom(slot);
            }
            try self.asm_.bind(done);
            try self.stubs.append(self.plan.arena, .{ .call_slow = .{ .label = slow, .symbol = if (by_value) null else inst.k, .argc = argc, .multiple = tail, .done = done } });
            if (tail) {
                try self.asm_.epilogue();
                return;
            }
            const status = try self.asm_.newLabel();
            const resume_at = try self.asm_.newLabel();
            try self.asm_.branchStatus(status);
            try self.asm_.bind(resume_at);
            try self.keep(inst.result, result_reg);
            try self.stubs.append(self.plan.arena, .{ .primary = .{ .label = status, .resume_at = resume_at, .fail = self.fail } });
        }

        fn branch(self: *Self, b: BlockId, next: BlockId, inst: *const ir.Inst) !void {
            const plan = self.plan.branch[b];
            var to_true = inst.targets[0];
            var to_false = inst.targets[1];
            var invert = plan.invert;
            if (to_true == next and (try self.edgeMoves(b, to_true)).len == 0) {
                std.mem.swap(BlockId, &to_true, &to_false);
                invert = !invert;
            }
            const true_moves = try self.edgeMoves(b, to_true);
            const if_true = if (true_moves.len == 0) self.labels[to_true] else try self.asm_.newLabel();
            const if_false = try self.asm_.newLabel();
            if (plan.compare) |compare| {
                var cond = compareCond(compare.op).?;
                if (invert) cond = cond.invert();
                const a = try self.use(self.plan.resolved(compare.operands[0]), t0);
                const c = try self.use(self.plan.resolved(compare.operands[1]), t1);
                if (checksFixnums(compare.op)) {
                    const slow = try self.asm_.newLabel();
                    try self.asm_.branchNotFixnum(a, c, slow);
                    try self.stubs.append(self.plan.arena, .{ .fallback = .{
                        .label = slow,
                        .which = fallbackOf(compare.op),
                        .operands = .{ a, c },
                        .count = 2,
                        .saves = try self.plan.liveAcross(self.plan.pos[self.plan.f.values.items[compare.result].inst]),
                        .if_true = if (invert) if_false else if_true,
                        .if_false = if (invert) if_true else if_false,
                        .setup = self.plan.stubSetsUp(b),
                        .fail = self.fail,
                    } });
                }
                try self.asm_.branchCmp(cond, a, c, if_true);
            } else {
                const r = try self.use(plan.value, t0);
                try self.asm_.branchNil(r, invert, if_true);
            }
            try self.asm_.bind(if_false);
            try self.parallelMove(try self.edgeMoves(b, to_false));
            if (to_false != next) try self.asm_.jump(self.labels[to_false]);
            if (true_moves.len > 0) try self.stubs.append(self.plan.arena, .{ .edge = .{ .label = if_true, .from = b, .to = to_true } });
        }

        fn stub(self: *Self, s: Stub) !void {
            switch (s) {
                .fallback => |fb| {
                    try self.asm_.bind(fb.label);
                    const slot = self.argSlot();
                    if (fb.k) |k| try self.constant(t1, k);
                    for (fb.operands[0..fb.count], 0..) |r, i| try self.asm_.storeSlot(r, slot + @as(u32, @intCast(i)));
                    const framed = fb.setup and self.plan.frameless;
                    if (framed) try self.asm_.prologue();
                    if (fb.setup) try self.setup();
                    for (fb.saves) |v| try self.asm_.storeSlot(self.plan.loc[v].reg, self.plan.home[v]);
                    try self.asm_.callFallback(@backingInt(fb.which), fb.count, slot);
                    try self.asm_.branchStatus(fb.fail);
                    if (fb.dst != NONE) try self.keep(fb.dst, result_reg);
                    for (fb.saves) |v| try self.asm_.loadSlot(self.plan.loc[v].reg, self.plan.home[v]);
                    if (framed) try self.asm_.leave();
                    if (fb.dst != NONE or fb.if_true == NONE) {
                        try self.asm_.jump(fb.resume_at);
                    } else {
                        try self.asm_.branchNil(result_reg, false, fb.if_true);
                        try self.asm_.jump(fb.if_false);
                    }
                },
                .retarget => |rt| {
                    try self.asm_.bind(rt.labels.entered);
                    try self.asm_.retarget(rt.argc, rt.slot, self.epilogue);
                    try self.asm_.jump(rt.labels.replaced);
                },
                .call_slow => |cs| {
                    try self.asm_.bind(cs.label);
                    const symbol: ?Ref = if (cs.symbol) |sym| .{ .kind = .symbol, .operand = sym.raw, .bits = sym.raw } else null;
                    try self.asm_.callSlow(symbol, cs.argc, self.argSlot() + 1, cs.multiple);
                    try self.asm_.jump(cs.done);
                },
                .primary => |pr| {
                    try self.asm_.bind(pr.label);
                    try self.asm_.branchStatusNotMultiple(pr.fail);
                    try self.asm_.callPrimary();
                    try self.asm_.jump(pr.resume_at);
                },
                .land => |l| {
                    try self.asm_.bind(l.label);
                    const slot = self.argSlot();
                    try self.asm_.loadSlot(t0, self.plan.catch_slot[l.enter]);
                    try self.asm_.storeSlot(t0, slot);
                    try self.asm_.callFallback(@backingInt(Fallback.catch_land), 1, slot);
                    try self.asm_.branchStatus(self.failLabel(self.plan.handler[l.enter]));
                    try self.asm_.jump(self.labels[self.plan.f.insts.items[l.enter].targets[0]]);
                },
                .edge => |e| {
                    try self.asm_.bind(e.label);
                    try self.parallelMove(try self.edgeMoves(e.from, e.to));
                    try self.asm_.jump(self.labels[e.to]);
                },
            }
        }
    };
}

/// Offsets native code reads at.
pub const offsets = struct {
    pub const limit = @offsetOf(Context, "limit");
    pub const floor = @offsetOf(Context, "floor");
    pub const err = @offsetOf(Context, "err");
    pub const nil = @offsetOf(Context, "nil");
    pub const t = @offsetOf(Context, "t");
    pub const fallback = @offsetOf(Context, "fallback");
    pub const call = @offsetOf(Context, "call");
    pub const primary = @offsetOf(Context, "primary");
    pub const retarget = @offsetOf(Context, "retarget");
    pub const entry = @offsetOf(Context, "entry");
    pub const cons_window = @offsetOf(Context, "cons_window");
    pub const fp = @offsetOf(Context, "fp");
    pub const frame = @offsetOf(Context, "frame");
    pub const function_entry = @offsetOf(function.HeapFunction, "native_entry");
    pub const function_arity = @offsetOf(function.HeapFunction, "native_arity");
    pub const heap_tag: comptime_int = @backingInt(value.Tag.heap);
    pub const cons_tag: comptime_int = @backingInt(value.Tag.cons);
    pub const single_float_tag: comptime_int = @backingInt(value.Tag.single_float);
    pub const function_type: comptime_int = @backingInt(heap.HeapType.function);
    pub const vector_type: comptime_int = @backingInt(heap.HeapType.vector);
    pub const array_rank = @offsetOf(heap.HeapArray, "rank");
    pub const array_displaced_to = @offsetOf(heap.HeapArray, "displaced_to");
    pub const array_storage = @offsetOf(heap.HeapArray, "storage");
    pub const array_storage_len = @offsetOf(heap.HeapArray, "storage_len");
};

comptime {
    std.debug.assert(@offsetOf(heap.HeapArray, "element_type") == offsets.array_rank + 4);
    std.debug.assert(@offsetOf(heap.HeapArray, "has_fill_pointer") == offsets.array_rank + 6);
}

comptime {
    std.debug.assert(offsets.t == offsets.nil + 8);
}
