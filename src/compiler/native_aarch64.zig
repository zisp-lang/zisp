//! The operations native code is lowered to, encoded for aarch64.

const std = @import("std");
const a = @import("aarch64.zig");
const native = @import("native.zig");

const Reg = a.Reg;
const Allocator = std.mem.Allocator;
const offsets = native.offsets;
const Ref = native.Ref;

const context: Reg = .x19;
const frame: Reg = .x20;
const nil: Reg = .x21;
const t: Reg = .x22;
const FRAME_BYTES = 16;

fn condition(c: native.Cond) a.Cond {
    return switch (c) {
        .eq => .eq,
        .ne => .ne,
        .lt => .lt,
        .ge => .ge,
        .gt => .gt,
        .le => .le,
    };
}

/// Where a native function's machine frame keeps, from its frame
/// pointer, the frame pointer of its caller and the address it returns
/// to.
pub const caller_fp_offset = 0;
pub const return_address_offset = 8;

/// Run `code` with the context, nil and t in the registers native code
/// keeps them in for the whole run, and `frame` as its frame.
pub fn enter() callconv(.naked) void {
    asm volatile (std.fmt.comptimePrint(
            \\stp x29, x30, [sp, #-48]!
            \\mov x29, sp
            \\stp x19, x20, [sp, #16]
            \\stp x21, x22, [sp, #32]
            \\mov x19, x0
            \\mov x20, x1
            \\ldp x21, x22, [x19, #{d}]
            \\blr x2
            \\ldp x21, x22, [sp, #32]
            \\ldp x19, x20, [sp, #16]
            \\ldp x29, x30, [sp], #48
            \\ret
        , .{offsets.nil}));
}

/// Where a tail call from the frame the VM entered goes to have the
/// runtime retarget it, and where it comes back.
pub const Retarget = native.Retarget;

pub const Assembler = struct {
    pub const pool = [_]Reg{ .x2, .x3, .x4, .x5, .x6, .x7, .x8, .x9, .x10, .x11, .x12, .x13, .x14 };

    allocator: Allocator,
    words: std.ArrayListUnmanaged(u32) = .empty,
    /// Where each label is bound, as a word index.
    labels: std.ArrayListUnmanaged(u32) = .empty,
    fixups: std.ArrayListUnmanaged(Fixup) = .empty,
    /// Words loaded by `ldr` from after the code, and the loads.
    literals: std.ArrayListUnmanaged(u64) = .empty,
    literal_refs: std.ArrayListUnmanaged(?Ref) = .empty,
    literal_loads: std.ArrayListUnmanaged(LiteralLoad) = .empty,
    relocs: std.ArrayListUnmanaged(native.Reloc) = .empty,

    const Fixup = struct {
        at: u32,
        label: u32,
        kind: union(enum) { b, b_cond: a.Cond, cbz: Reg, cbnz: Reg },
    };

    const LiteralLoad = struct { at: u32, literal: u32, rt: Reg };

    pub fn init(allocator: Allocator) Assembler {
        return .{ .allocator = allocator };
    }

    fn phys(r: u8) Reg {
        return switch (r) {
            native.t0 => .x16,
            native.t1 => .x17,
            native.t2 => .x15,
            native.result_reg => .x0,
            else => pool[r],
        };
    }

    fn emit(self: *Assembler, word: u32) !void {
        try self.words.append(self.allocator, word);
    }

    pub fn newLabel(self: *Assembler) !u32 {
        try self.labels.append(self.allocator, std.math.maxInt(u32));
        return @intCast(self.labels.items.len - 1);
    }

    pub fn bind(self: *Assembler, label: u32) !void {
        self.labels.items[label] = @intCast(self.words.items.len);
    }

    fn branchTo(self: *Assembler, label: u32, kind: @FieldType(Fixup, "kind")) !void {
        try self.fixups.append(self.allocator, .{ .at = @intCast(self.words.items.len), .label = label, .kind = kind });
        try self.emit(0);
    }

    pub fn finish(self: *Assembler) ![]const u8 {
        for (self.fixups.items) |fixup| {
            const offset: i32 = (@as(i32, @intCast(self.labels.items[fixup.label])) - @as(i32, @intCast(fixup.at))) * 4;
            self.words.items[fixup.at] = switch (fixup.kind) {
                .b => a.b(offset),
                .b_cond => |c| a.bCond(c, offset),
                .cbz => |r| a.cbz(r, offset),
                .cbnz => |r| a.cbnz(r, offset),
            };
        }
        if (self.literals.items.len > 0 and self.words.items.len % 2 != 0) try self.emit(a.brk(0));
        const pool_start = self.words.items.len;
        for (self.literals.items, self.literal_refs.items, 0..) |literal, ref, i| {
            if (ref) |r| try self.relocs.append(self.allocator, .{ .at = @intCast((pool_start + i * 2) * 4), .kind = r.kind, .operand = r.operand });
            try self.emit(@truncate(literal));
            try self.emit(@truncate(literal >> 32));
        }
        for (self.literal_loads.items) |load| {
            const offset: i32 = (@as(i32, @intCast(pool_start + load.literal * 2)) - @as(i32, @intCast(load.at))) * 4;
            self.words.items[load.at] = a.ldrLiteral(load.rt, offset);
        }
        const bytes = try self.allocator.alloc(u8, self.words.items.len * 4);
        for (self.words.items, 0..) |word, i| std.mem.writeInt(u32, bytes[i * 4 ..][0..4], word, .little);
        return bytes;
    }

    fn movImm(self: *Assembler, rd: Reg, bits: u64) !void {
        if (bits == 0) return self.emit(a.movz(rd, 0, 0));
        if (~bits < 0x10000) return self.emit(a.movn(rd, @intCast(~bits), 0));
        var first = true;
        for (0..4) |hw| {
            const part: u16 = @truncate(bits >> @intCast(hw * 16));
            if (part == 0) continue;
            try self.emit(if (first) a.movz(rd, part, @intCast(hw)) else a.movk(rd, part, @intCast(hw)));
            first = false;
        }
    }

    /// The words a loader has to patch, once `finish` has laid out the
    /// literal pool.
    pub fn relocations(self: *const Assembler) []const native.Reloc {
        return self.relocs.items;
    }

    /// Load `ref`'s word from the literal pool.
    fn loadLiteral(self: *Assembler, rd: Reg, ref: Ref) !void {
        const index = std.mem.indexOfScalar(u64, self.literals.items, ref.bits) orelse blk: {
            try self.literals.append(self.allocator, ref.bits);
            try self.literal_refs.append(self.allocator, ref);
            break :blk self.literals.items.len - 1;
        };
        try self.literal_loads.append(self.allocator, .{ .at = @intCast(self.words.items.len), .literal = @intCast(index), .rt = rd });
        try self.emit(0);
    }

    /// `rd = rn + imm`, for an `imm` past what one add holds.
    fn addLarge(self: *Assembler, rd: Reg, rn: Reg, amount: u64) !void {
        if (amount < 4096) return self.emit(a.addImm(rd, rn, @intCast(amount)));
        try self.movImm(.x17, amount);
        try self.emit(a.add(rd, rn, .x17));
    }

    fn slotOffset(slot: u32) u15 {
        return @intCast(slot * 8);
    }

    /// Push the machine frame the frame walk follows.
    pub fn prologue(self: *Assembler) !void {
        try self.emit(a.stp(.pre, .x29, .x30, Reg.sp, -FRAME_BYTES));
        try self.emit(a.addImm(.x29, Reg.sp, 0));
    }

    pub fn leave(self: *Assembler) !void {
        try self.emit(a.ldp(.post, .x29, .x30, Reg.sp, FRAME_BYTES));
    }

    /// Check there is room on both stacks for the frame, and fill the
    /// slots past the positional ones with nil.
    pub fn setup(self: *Assembler, slots: u32, positional: u32, needed: u32, exhausted: u32) !void {
        try self.emit(a.addImm(.x16, Reg.sp, 0));
        try self.emit(a.ldr(.x17, context, offsets.floor));
        try self.emit(a.cmp(.x16, .x17));
        try self.branchTo(exhausted, .{ .b_cond = .lo });
        try self.addLarge(.x16, frame, @as(u64, needed) * 8);
        try self.emit(a.ldr(.x17, context, offsets.limit));
        try self.emit(a.cmp(.x16, .x17));
        try self.branchTo(exhausted, .{ .b_cond = .hi });
        var slot = positional;
        while (slot < slots) : (slot += 1) try self.emit(a.str(nil, frame, slotOffset(slot)));
    }

    pub fn epilogue(self: *Assembler) !void {
        try self.leave();
        try self.emit(a.ret());
    }

    /// Return from a function that has not pushed its machine frame.
    pub fn ret(self: *Assembler) !void {
        try self.emit(a.ret());
    }

    pub fn mov(self: *Assembler, dst: u8, src: u8) !void {
        if (phys(dst) == phys(src)) return;
        try self.emit(a.mov(phys(dst), phys(src)));
    }

    pub fn imm(self: *Assembler, dst: u8, bits: u64) !void {
        try self.movImm(phys(dst), bits);
    }

    pub fn loadSlot(self: *Assembler, dst: u8, slot: u32) !void {
        try self.emit(a.ldr(phys(dst), frame, slotOffset(slot)));
    }

    pub fn storeSlot(self: *Assembler, src: u8, slot: u32) !void {
        try self.emit(a.str(phys(src), frame, slotOffset(slot)));
    }

    pub fn immRef(self: *Assembler, dst: u8, ref: Ref) !void {
        try self.loadLiteral(phys(dst), ref);
    }

    pub fn loadAbs(self: *Assembler, dst: u8, address: Ref) !void {
        try self.loadLiteral(phys(dst), address);
        try self.emit(a.ldr(phys(dst), phys(dst), 0));
    }

    pub fn jump(self: *Assembler, label: u32) !void {
        try self.branchTo(label, .b);
    }

    pub fn branchCmp(self: *Assembler, c: native.Cond, x: u8, y: u8, label: u32) !void {
        try self.emit(a.cmp(phys(x), phys(y)));
        try self.branchTo(label, .{ .b_cond = condition(c) });
    }

    /// Branch when `x` is nil, or when it is not.
    pub fn branchNil(self: *Assembler, x: u8, when_nil: bool, label: u32) !void {
        try self.emit(a.cmp(phys(x), nil));
        try self.branchTo(label, .{ .b_cond = if (when_nil) .eq else .ne });
    }

    pub fn branchNotFixnum(self: *Assembler, x: u8, y: ?u8, label: u32) !void {
        var tested = phys(x);
        if (y) |other| {
            try self.emit(a.orr(.x15, phys(x), phys(other)));
            tested = .x15;
        }
        try self.emit(a.tstImm(tested, 7).?);
        try self.branchTo(label, .{ .b_cond = .ne });
    }

    /// Branch when the word at `flag` is not zero.
    pub fn branchInterrupt(self: *Assembler, flag: Ref, label: u32) !void {
        try self.loadLiteral(.x15, flag);
        try self.emit(a.ldr(.x15, .x15, 0));
        try self.branchTo(label, .{ .cbnz = .x15 });
    }

    pub fn branchNotTag(self: *Assembler, x: u8, tag: u3, label: u32) !void {
        try self.emit(a.andImm(.x15, phys(x), 7).?);
        try self.emit(a.cmpImm(.x15, tag));
        try self.branchTo(label, .{ .b_cond = .ne });
    }

    pub fn branchEqImm(self: *Assembler, x: u8, bits: u12, label: u32) !void {
        try self.emit(a.cmpImm(phys(x), bits));
        try self.branchTo(label, .{ .b_cond = .eq });
    }

    /// Load the word `disp` bytes from the address in `base`.
    pub fn loadField(self: *Assembler, dst: u8, base: u8, disp: i9) !void {
        try self.emit(a.ldur(phys(dst), phys(base), disp));
    }

    /// Make a cons of `car` and `cdr` in `dst` from the heap's cons
    /// window, or go to `slow` when the window has no cell left.
    pub fn allocCons(self: *Assembler, dst: u8, car: u8, cdr: u8, slow: u32) !void {
        const d = phys(dst);
        try self.emit(a.ldr(.x0, context, offsets.cons_window));
        try self.emit(a.ldr(d, .x0, 0));
        try self.emit(a.addImm(d, d, 16));
        try self.emit(a.ldr(.x1, .x0, 8));
        try self.emit(a.cmp(d, .x1));
        try self.branchTo(slow, .{ .b_cond = .hi });
        try self.emit(a.str(d, .x0, 0));
        try self.emit(a.stur(phys(car), d, -16));
        try self.emit(a.stur(phys(cdr), d, -8));
        try self.emit(a.subImm(d, d, 16 - offsets.cons_tag));
    }

    /// Branch to `slow` unless `vector` is a vector of rank 1, not
    /// displaced, whose word holding its rank, masked by `layout`, is 1, and `index` is a fixnum below its length. Leaves the
    /// element's address in x0.
    fn elementAddress(self: *Assembler, vector: u8, index: u8, layout: u64, slow: u32) !void {
        const v = phys(vector);
        const untag = -@as(i9, offsets.heap_tag);
        try self.emit(a.andImm(.x0, v, 7).?);
        try self.emit(a.cmpImm(.x0, offsets.heap_tag));
        try self.branchTo(slow, .{ .b_cond = .ne });
        try self.emit(a.ldurb(.x0, v, untag));
        try self.emit(a.cmpImm(.x0, offsets.vector_type));
        try self.branchTo(slow, .{ .b_cond = .ne });
        try self.emit(a.ldur(.x0, v, untag + offsets.array_rank));
        try self.emit(a.andImm(.x0, .x0, layout).?);
        try self.emit(a.cmpImm(.x0, 1));
        try self.branchTo(slow, .{ .b_cond = .ne });
        try self.emit(a.ldur(.x0, v, untag + offsets.array_displaced_to));
        try self.emit(a.cmp(.x0, nil));
        try self.branchTo(slow, .{ .b_cond = .ne });
        try self.emit(a.tstImm(phys(index), 7).?);
        try self.branchTo(slow, .{ .b_cond = .ne });
        try self.emit(a.ldur(.x0, v, untag + offsets.array_storage_len));
        try self.emit(a.lslImm(.x0, .x0, 3));
        try self.emit(a.cmp(phys(index), .x0));
        try self.branchTo(slow, .{ .b_cond = .hs });
        try self.emit(a.ldur(.x0, v, untag + offsets.array_storage));
        try self.emit(a.add(.x0, .x0, phys(index)));
    }

    /// `dst` = the element of `vector` at `index`, or go to `slow`.
    pub fn vectorRef(self: *Assembler, dst: u8, vector: u8, index: u8, layout: u64, slow: u32) !void {
        try self.elementAddress(vector, index, layout, slow);
        try self.emit(a.ldr(phys(dst), .x0, 0));
    }

    /// Store `stored` as the element of `vector` at `index`, or go to
    /// `slow`, which it also does when `stored` points into the heap,
    /// since that store needs the collector's write barrier.
    pub fn vectorSet(self: *Assembler, vector: u8, index: u8, stored: u8, layout: u64, slow: u32) !void {
        try self.emit(a.andImm(.x1, phys(stored), 7).?);
        try self.emit(a.cmpImm(.x1, offsets.cons_tag));
        try self.branchTo(slow, .{ .b_cond = .eq });
        try self.emit(a.cmpImm(.x1, offsets.heap_tag));
        try self.branchTo(slow, .{ .b_cond = .eq });
        try self.elementAddress(vector, index, layout, slow);
        try self.emit(a.str(phys(stored), .x0, 0));
    }

    pub fn storeAbs(self: *Assembler, src: u8, address: Ref) !void {
        try self.loadLiteral(.x17, address);
        try self.emit(a.str(phys(src), .x17, 0));
    }

    pub fn setCmp(self: *Assembler, dst: u8, c: native.Cond, x: u8, y: u8) !void {
        try self.emit(a.cmp(phys(x), phys(y)));
        try self.emit(a.csel(phys(dst), t, nil, condition(c)));
    }

    pub fn setNil(self: *Assembler, dst: u8, x: u8) !void {
        try self.emit(a.cmp(phys(x), nil));
        try self.emit(a.csel(phys(dst), t, nil, .eq));
    }

    /// `dst = x op y`, branching to `overflow`, when there is one, if
    /// the result is past the fixnums.
    pub fn arith(self: *Assembler, op: native.Arith, dst: u8, x: u8, y: u8, overflow: ?u32) !void {
        const d = phys(dst);
        switch (op) {
            .add => try self.emit(if (overflow == null) a.add(d, phys(x), phys(y)) else a.adds(d, phys(x), phys(y))),
            .sub => try self.emit(if (overflow == null) a.sub(d, phys(x), phys(y)) else a.subs(d, phys(x), phys(y))),
            .mul => {
                try self.emit(a.asrImm(.x0, phys(x), 3));
                try self.emit(a.mul(d, .x0, phys(y)));
                const label = overflow orelse return;
                try self.emit(a.smulh(.x1, .x0, phys(y)));
                try self.emit(a.asrImm(.x0, d, 63));
                try self.emit(a.cmp(.x1, .x0));
                return self.branchTo(label, .{ .b_cond = .ne });
            },
        }
        if (overflow) |label| try self.branchTo(label, .{ .b_cond = .vs });
    }

    /// Put the single-float in the high half of `src` in `dst`.
    fn unboxFloat(self: *Assembler, dst: a.FReg, src: u8) !void {
        try self.emit(a.lsrImm(.x1, phys(src), 32));
        try self.emit(a.fmovToFloat(dst, .x1));
    }

    /// `dst = x op y` for two single-floats, branching to `slow` when
    /// the result is infinite or not a number, or a product underflowed
    /// to zero.
    pub fn floatArith(self: *Assembler, op: native.Arith, dst: u8, x: u8, y: u8, slow: u32) !void {
        try self.unboxFloat(.s0, x);
        try self.unboxFloat(.s1, y);
        try self.emit(switch (op) {
            .add => a.fadd(.s0, .s0, .s1),
            .sub => a.fsub(.s0, .s0, .s1),
            .mul => a.fmul(.s0, .s0, .s1),
        });
        try self.emit(a.fmovFromFloat(.x1, .s0));
        try self.emit(a.andImm(.x15, .x1, 0x7f800000).?);
        try self.emit(a.lsrImm(.x15, .x15, 23));
        try self.emit(a.cmpImm(.x15, 0xff));
        try self.branchTo(slow, .{ .b_cond = .eq });
        if (op == .mul) {
            const done = try self.newLabel();
            try self.emit(a.lslImm(.x15, .x1, 33));
            try self.branchTo(done, .{ .cbnz = .x15 });
            try self.emit(a.lslImm(.x15, phys(x), 1));
            try self.emit(a.lsrImm(.x15, .x15, 33));
            try self.branchTo(done, .{ .cbz = .x15 });
            try self.emit(a.lslImm(.x15, phys(y), 1));
            try self.emit(a.lsrImm(.x15, .x15, 33));
            try self.branchTo(slow, .{ .cbnz = .x15 });
            try self.bind(done);
        }
        try self.emit(a.lslImm(phys(dst), .x1, 32));
        try self.emit(a.orrImm(phys(dst), phys(dst), offsets.single_float_tag).?);
    }

    /// `dst = (x c y)` for two single-floats, false when either is not
    /// a number.
    pub fn setFloatCmp(self: *Assembler, dst: u8, c: native.Cond, x: u8, y: u8) !void {
        try self.unboxFloat(.s0, x);
        try self.unboxFloat(.s1, y);
        try self.emit(a.fcmp(.s0, .s1));
        const ordered: a.Cond = switch (c) {
            .lt => .mi,
            .le => .ls,
            else => condition(c),
        };
        try self.emit(a.csel(phys(dst), t, nil, ordered));
    }

    pub fn arithImm(self: *Assembler, op: native.Arith, dst: u8, x: u8, amount: u12, overflow: ?u32) !void {
        try self.emit(switch (op) {
            .add => if (overflow == null) a.addImm(phys(dst), phys(x), amount) else a.addsImm(phys(dst), phys(x), amount),
            else => if (overflow == null) a.subImm(phys(dst), phys(x), amount) else a.subsImm(phys(dst), phys(x), amount),
        });
        if (overflow) |label| try self.branchTo(label, .{ .b_cond = .vs });
    }

    pub fn callFallback(self: *Assembler, which: u8, count: u8, slot: u32) !void {
        try self.noteFrame();
        try self.emit(a.mov(.x0, context));
        try self.emit(a.movz(.x1, which, 0));
        try self.addLarge(.x2, frame, @as(u64, slot) * 8);
        try self.emit(a.movz(.x3, count, 0));
        try self.emit(a.ldr(.x16, context, offsets.fallback));
        try self.emit(a.blr(.x16));
    }

    pub fn callPrimary(self: *Assembler) !void {
        try self.emit(a.mov(.x0, context));
        try self.emit(a.ldr(.x16, context, offsets.primary));
        try self.emit(a.blr(.x16));
    }

    /// Call the function in the cell at `cell` directly when it is
    /// native code taking `argc` arguments, and branch to `slow`
    /// otherwise.
    /// Call the function in `cell` directly when it has native code that
    /// takes `argc` arguments, which are in the slots from `slot`, or go
    /// to `slow`. A tail call moves the arguments to the frame's first
    /// slots and jumps, so the callee's frame replaces this one.
    pub fn callGlobal(self: *Assembler, cell: Ref, argc: u32, slot: u32, slow: u32, tail: ?Retarget) !void {
        try self.loadLiteral(.x16, cell);
        try self.emit(a.ldr(.x16, .x16, 0));
        try self.callLoaded(argc, slot, slow, tail);
    }

    /// `callGlobal` for the function in `callee`.
    pub fn callValue(self: *Assembler, callee: u8, argc: u32, slot: u32, slow: u32, tail: ?Retarget) !void {
        if (phys(callee) != .x16) try self.emit(a.mov(.x16, phys(callee)));
        try self.callLoaded(argc, slot, slow, tail);
    }

    fn callLoaded(self: *Assembler, argc: u32, slot: u32, slow: u32, tail: ?Retarget) !void {
        const untag = -@as(i9, offsets.heap_tag);
        try self.emit(a.andImm(.x17, .x16, 7).?);
        try self.emit(a.cmpImm(.x17, offsets.heap_tag));
        try self.branchTo(slow, .{ .b_cond = .ne });
        try self.emit(a.ldurb(.x17, .x16, untag));
        try self.emit(a.cmpImm(.x17, offsets.function_type));
        try self.branchTo(slow, .{ .b_cond = .ne });
        try self.emit(a.ldur(.x17, .x16, untag + offsets.function_arity));
        try self.emit(a.cmpImm(.x17, @intCast(argc)));
        try self.branchTo(slow, .{ .b_cond = .ne });
        if (tail) |labels| {
            try self.emit(a.ldr(.x17, context, offsets.entry));
            try self.emit(a.cmp(frame, .x17));
            try self.branchTo(labels.entered, .{ .b_cond = .eq });
            try self.emit(a.stur(.x16, frame, -8));
            try self.bind(labels.replaced);
            try self.emit(a.ldur(.x16, .x16, untag + offsets.function_entry));
            for (0..argc) |i| {
                try self.loadSlot(native.t1, slot + 1 + @as(u32, @intCast(i)));
                try self.storeSlot(native.t1, @intCast(i));
            }
            try self.leave();
            return self.emit(a.br(.x16));
        }
        try self.emit(a.str(.x16, frame, slotOffset(slot)));
        try self.emit(a.ldur(.x16, .x16, untag + offsets.function_entry));
        const callee_frame = @as(u64, slot + 1) * 8;
        try self.addLarge(frame, frame, callee_frame);
        try self.emit(a.blr(.x16));
    }

    /// Point the frame register back at this frame after a direct call
    /// whose arguments started at `slot`.
    pub fn returnedFrom(self: *Assembler, slot: u32) !void {
        const callee_frame = @as(u64, slot + 1) * 8;
        if (callee_frame < 4096) return self.emit(a.subImm(frame, frame, @intCast(callee_frame)));
        try self.movImm(.x17, callee_frame);
        try self.emit(a.sub(frame, frame, .x17));
    }

    /// Have the runtime make the frame the VM entered stand for the
    /// function a tail call from it is about to run, which is in x16 and
    /// stays there.
    pub fn retarget(self: *Assembler, argc: u32, slot: u32, failed: u32) !void {
        try self.emit(a.str(.x16, frame, slotOffset(slot)));
        try self.emit(a.mov(.x0, context));
        try self.emit(a.mov(.x1, .x16));
        try self.movImm(.x2, argc);
        try self.emit(a.ldr(.x16, context, offsets.retarget));
        try self.emit(a.blr(.x16));
        try self.branchStatus(failed);
        try self.emit(a.ldr(.x16, frame, slotOffset(slot)));
    }

    /// Where the next instruction goes, in bytes from the start.
    pub fn position(self: *const Assembler) u32 {
        return @intCast(self.words.items.len * 4);
    }

    /// Leave the frame pointer and the frame where a runtime entry finds
    /// them.
    fn noteFrame(self: *Assembler) !void {
        try self.emit(a.str(.x29, context, offsets.fp));
        try self.emit(a.str(frame, context, offsets.frame));
    }

    /// Call the function in `symbol`'s cell through the runtime, with
    /// the arguments in the slots from `slot`, or with no symbol the
    /// function in the slot before them. That slot, which a direct call
    /// puts the callee in, gets NIL.
    pub fn callSlow(self: *Assembler, symbol: ?Ref, argc: u32, slot: u32, multiple: bool) !void {
        if (symbol == null) try self.emit(a.ldr(.x1, frame, slotOffset(slot - 1)));
        try self.emit(a.str(nil, frame, slotOffset(slot - 1)));
        try self.noteFrame();
        try self.emit(a.mov(.x0, context));
        if (symbol) |sym| try self.loadLiteral(.x1, sym);
        try self.addLarge(.x2, frame, @as(u64, slot) * 8);
        try self.emit(a.movz(.x3, @intCast(argc), 0));
        try self.emit(a.movz(.x4, @intFromBool(multiple), 0));
        try self.emit(a.ldr(.x16, context, offsets.call));
        try self.emit(a.blr(.x16));
    }

    pub fn branchStatus(self: *Assembler, label: u32) !void {
        try self.branchTo(label, .{ .cbnz = .x1 });
    }

    pub fn branchStatusNotMultiple(self: *Assembler, label: u32) !void {
        try self.emit(a.cmpImm(.x1, native.Status.multiple));
        try self.branchTo(label, .{ .b_cond = .ne });
    }

    pub fn setReturn(self: *Assembler, src: u8) !void {
        if (phys(src) != .x0) try self.emit(a.mov(.x0, phys(src)));
        try self.emit(a.movz(.x1, native.Status.one, 0));
    }

    pub fn fail(self: *Assembler, err: u64) !void {
        try self.movImm(.x16, err);
        try self.emit(a.str(.x16, context, offsets.err));
        try self.emit(a.movz(.x1, native.Status.failed, 0));
    }
};
