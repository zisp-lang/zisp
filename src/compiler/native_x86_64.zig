//! The operations native code is lowered to, encoded for x86_64 with
//! the System V calling convention.

const std = @import("std");
const x = @import("x86_64.zig");
const native = @import("native.zig");

const Reg = x.Reg;
const Allocator = std.mem.Allocator;
const offsets = native.offsets;
const Ref = native.Ref;

const context: Reg = .rbx;
const frame: Reg = .r12;
const nil: Reg = .r13;
const t: Reg = .r14;

fn condition(c: native.Cond) x.Cond {
    return switch (c) {
        .eq => .e,
        .ne => .ne,
        .lt => .l,
        .ge => .ge,
        .gt => .g,
        .le => .le,
    };
}

fn ctx(offset: usize) x.Mem {
    return .{ .base = context, .disp = @intCast(offset) };
}

fn slotMem(slot: u32) x.Mem {
    return .{ .base = frame, .disp = @intCast(slot * 8) };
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
            \\pushq %%rbp
            \\movq %%rsp, %%rbp
            \\pushq %%rbx
            \\pushq %%r12
            \\pushq %%r13
            \\pushq %%r14
            \\pushq %%r15
            \\subq $8, %%rsp
            \\movq %%rdi, %%rbx
            \\movq %%rsi, %%r12
            \\movq {d}(%%rbx), %%r13
            \\movq {d}(%%rbx), %%r14
            \\callq *%%rdx
            \\addq $8, %%rsp
            \\popq %%r15
            \\popq %%r14
            \\popq %%r13
            \\popq %%r12
            \\popq %%rbx
            \\popq %%rbp
            \\retq
        , .{ offsets.nil, offsets.t }));
}

pub const Assembler = struct {
    pub const pool = [_]Reg{ .rcx, .rdx, .rsi, .rdi, .r8, .r9 };

    code: x.Code,
    /// Where each label is bound, as a byte offset.
    labels: std.ArrayListUnmanaged(u32) = .empty,
    /// Branches, by where each starts and how long it is, whose last
    /// four bytes are the offset to their label.
    fixups: std.ArrayListUnmanaged(Fixup) = .empty,
    relocs: std.ArrayListUnmanaged(native.Reloc) = .empty,

    const Fixup = struct { at: u32, len: u8, label: u32 };

    pub fn init(allocator: Allocator) Assembler {
        return .{ .code = .{ .allocator = allocator } };
    }

    fn phys(r: u8) Reg {
        return switch (r) {
            native.t0 => .rax,
            native.t1 => .r11,
            native.t2 => .r10,
            native.result_reg => .rax,
            else => pool[r],
        };
    }

    fn here(self: *const Assembler) u32 {
        return @intCast(self.code.bytes.items.len);
    }

    pub fn newLabel(self: *Assembler) !u32 {
        try self.labels.append(self.code.allocator, std.math.maxInt(u32));
        return @intCast(self.labels.items.len - 1);
    }

    pub fn bind(self: *Assembler, label: u32) !void {
        self.labels.items[label] = self.here();
    }

    fn fixup(self: *Assembler, at: u32, label: u32) !void {
        try self.fixups.append(self.code.allocator, .{ .at = at, .len = @intCast(self.here() - at), .label = label });
    }

    pub fn finish(self: *Assembler) ![]const u8 {
        const bytes = self.code.bytes.items;
        for (self.fixups.items) |f| {
            const next: i64 = f.at + f.len;
            const offset: i32 = @intCast(@as(i64, self.labels.items[f.label]) - next);
            std.mem.writeInt(i32, bytes[f.at + f.len - 4 ..][0..4], offset, .little);
        }
        return bytes;
    }

    /// The words a loader has to patch.
    pub fn relocations(self: *const Assembler) []const native.Reloc {
        return self.relocs.items;
    }

    /// Put `ref`'s word in `dst`, as the last eight bytes of the
    /// instruction, where a loader can patch it.
    fn movRef(self: *Assembler, dst: Reg, ref: Ref) !void {
        try self.code.movImm64(dst, ref.bits);
        try self.relocs.append(self.code.allocator, .{ .at = self.here() - 8, .kind = ref.kind, .operand = ref.operand });
    }

    fn movImm(self: *Assembler, dst: Reg, bits: u64) !void {
        const signed: i64 = @bitCast(bits);
        if (bits == 0) return self.code.xor32(dst, dst);
        if (bits <= std.math.maxInt(u32)) return self.code.movImm32(dst, @intCast(bits));
        if (std.math.cast(i32, signed)) |small| return self.code.movImm(dst, small);
        try self.code.movImm64(dst, bits);
    }

    /// Push the machine frame the frame walk follows.
    pub fn prologue(self: *Assembler) !void {
        try self.code.push(.rbp);
        try self.code.mov(.rbp, .rsp);
    }

    pub fn leave(self: *Assembler) !void {
        try self.code.pop(.rbp);
    }

    /// Check there is room on both stacks for the frame, and fill the
    /// slots past the positional ones with nil.
    pub fn setup(self: *Assembler, slots: u32, positional: u32, needed: u32, exhausted: u32) !void {
        try self.code.aluLoad(.cmp, .rsp, ctx(offsets.floor));
        try self.jcc(.b, exhausted);
        try self.code.lea(.rax, slotMem(needed));
        try self.code.aluLoad(.cmp, .rax, ctx(offsets.limit));
        try self.jcc(.a, exhausted);
        var slot = positional;
        while (slot < slots) : (slot += 1) try self.code.store(slotMem(slot), nil);
    }

    pub fn epilogue(self: *Assembler) !void {
        try self.leave();
        try self.code.ret();
    }

    /// Return from a function that has not pushed its machine frame.
    pub fn ret(self: *Assembler) !void {
        try self.code.ret();
    }

    pub fn mov(self: *Assembler, dst: u8, src: u8) !void {
        if (phys(dst) == phys(src)) return;
        try self.code.mov(phys(dst), phys(src));
    }

    pub fn imm(self: *Assembler, dst: u8, bits: u64) !void {
        try self.movImm(phys(dst), bits);
    }

    pub fn loadSlot(self: *Assembler, dst: u8, slot: u32) !void {
        try self.code.load(phys(dst), slotMem(slot));
    }

    pub fn storeSlot(self: *Assembler, src: u8, slot: u32) !void {
        try self.code.store(slotMem(slot), phys(src));
    }

    pub fn immRef(self: *Assembler, dst: u8, ref: Ref) !void {
        try self.movRef(phys(dst), ref);
    }

    pub fn loadAbs(self: *Assembler, dst: u8, address: Ref) !void {
        try self.movRef(phys(dst), address);
        try self.code.load(phys(dst), .{ .base = phys(dst) });
    }

    pub fn jump(self: *Assembler, label: u32) !void {
        const at = self.here();
        try self.code.jmp(0);
        try self.fixup(at, label);
    }

    fn jcc(self: *Assembler, c: x.Cond, label: u32) !void {
        const at = self.here();
        try self.code.jcc(c, 0);
        try self.fixup(at, label);
    }

    pub fn branchCmp(self: *Assembler, c: native.Cond, a: u8, b: u8, label: u32) !void {
        try self.code.alu(.cmp, phys(a), phys(b));
        try self.jcc(condition(c), label);
    }

    /// Branch when `a` is nil, or when it is not.
    pub fn branchNil(self: *Assembler, a: u8, when_nil: bool, label: u32) !void {
        try self.code.alu(.cmp, phys(a), nil);
        try self.jcc(if (when_nil) .e else .ne, label);
    }

    pub fn branchNotFixnum(self: *Assembler, a: u8, b: ?u8, label: u32) !void {
        var tested = phys(a);
        if (b) |other| {
            try self.code.mov(.r10, phys(a));
            try self.code.alu(.@"or", .r10, phys(other));
            tested = .r10;
        }
        try self.code.testImm(tested, 7);
        try self.jcc(.ne, label);
    }

    /// Jump when the word at `flag` is not zero.
    pub fn branchInterrupt(self: *Assembler, flag: Ref, label: u32) !void {
        try self.movRef(.r10, flag);
        try self.code.aluStoreImm(.cmp, .{ .base = .r10 }, 0);
        try self.jcc(.ne, label);
    }

    pub fn branchNotTag(self: *Assembler, a: u8, tag: u3, label: u32) !void {
        try self.code.mov(.r10, phys(a));
        try self.code.aluImm(.@"and", .r10, 7);
        try self.code.aluImm(.cmp, .r10, tag);
        try self.jcc(.ne, label);
    }

    pub fn branchEqImm(self: *Assembler, a: u8, bits: u12, label: u32) !void {
        try self.code.aluImm(.cmp, phys(a), bits);
        try self.jcc(.e, label);
    }

    /// Load the word `disp` bytes from the address in `base`.
    pub fn loadField(self: *Assembler, dst: u8, base: u8, disp: i9) !void {
        try self.code.load(phys(dst), .{ .base = phys(base), .disp = disp });
    }

    /// Make a cons of `car` and `cdr` in `dst` from the heap's cons
    /// window, or go to `slow` when the window has no cell left.
    pub fn allocCons(self: *Assembler, dst: u8, car: u8, cdr: u8, slow: u32) !void {
        const d = phys(dst);
        try self.code.load(.r15, ctx(offsets.cons_window));
        try self.code.load(d, .{ .base = .r15 });
        try self.code.aluImm(.add, d, 16);
        try self.code.aluLoad(.cmp, d, .{ .base = .r15, .disp = 8 });
        try self.jcc(.a, slow);
        try self.code.store(.{ .base = .r15 }, d);
        try self.code.store(.{ .base = d, .disp = -16 }, phys(car));
        try self.code.store(.{ .base = d, .disp = -8 }, phys(cdr));
        try self.code.lea(d, .{ .base = d, .disp = offsets.cons_tag - 16 });
    }

    /// Branch to `slow` unless `vector` is a vector of rank 1, not
    /// displaced, whose word holding its rank, in its low `layout_bits`
    /// bits, is 1, and `index` is a fixnum below its
    /// length. Leaves the element's address in r15.
    fn elementAddress(self: *Assembler, vector: u8, index: u8, layout_bits: u6, slow: u32) !void {
        const v = phys(vector);
        const untag = -@as(i32, offsets.heap_tag);
        try self.code.mov(.r15, v);
        try self.code.aluImm(.@"and", .r15, 7);
        try self.code.aluImm(.cmp, .r15, offsets.heap_tag);
        try self.jcc(.ne, slow);
        try self.code.load(.r15, .{ .base = v, .disp = untag });
        try self.code.aluImm(.@"and", .r15, 0xff);
        try self.code.aluImm(.cmp, .r15, offsets.vector_type);
        try self.jcc(.ne, slow);
        try self.code.load(.r15, .{ .base = v, .disp = untag + offsets.array_rank });
        try self.code.shiftImm(.shl, .r15, 0 -% layout_bits);
        try self.code.shiftImm(.shr, .r15, 0 -% layout_bits);
        try self.code.aluImm(.cmp, .r15, 1);
        try self.jcc(.ne, slow);
        try self.code.load(.r15, .{ .base = v, .disp = untag + offsets.array_displaced_to });
        try self.code.alu(.cmp, .r15, nil);
        try self.jcc(.ne, slow);
        try self.code.testImm(phys(index), 7);
        try self.jcc(.ne, slow);
        try self.code.load(.r15, .{ .base = v, .disp = untag + offsets.array_storage_len });
        try self.code.shiftImm(.shl, .r15, 3);
        try self.code.alu(.cmp, phys(index), .r15);
        try self.jcc(.ae, slow);
        try self.code.load(.r15, .{ .base = v, .disp = untag + offsets.array_storage });
        try self.code.alu(.add, .r15, phys(index));
    }

    pub fn vectorRef(self: *Assembler, dst: u8, vector: u8, index: u8, layout: u64, slow: u32) !void {
        try self.elementAddress(vector, index, layoutBits(layout), slow);
        try self.code.load(phys(dst), .{ .base = .r15 });
    }

    pub fn vectorSet(self: *Assembler, vector: u8, index: u8, stored: u8, layout: u64, slow: u32) !void {
        try self.code.mov(.r15, phys(stored));
        try self.code.aluImm(.@"and", .r15, 7);
        try self.code.aluImm(.cmp, .r15, offsets.cons_tag);
        try self.jcc(.e, slow);
        try self.code.aluImm(.cmp, .r15, offsets.heap_tag);
        try self.jcc(.e, slow);
        try self.elementAddress(vector, index, layoutBits(layout), slow);
        try self.code.store(.{ .base = .r15 }, phys(stored));
    }

    fn layoutBits(layout: u64) u6 {
        return @intCast(64 - @clz(layout));
    }

    pub fn storeAbs(self: *Assembler, src: u8, address: Ref) !void {
        try self.movRef(.r11, address);
        try self.code.store(.{ .base = .r11 }, phys(src));
    }

    pub fn setCmp(self: *Assembler, dst: u8, c: native.Cond, a: u8, b: u8) !void {
        try self.code.alu(.cmp, phys(a), phys(b));
        try self.code.mov(phys(dst), nil);
        try self.code.cmov(condition(c), phys(dst), t);
    }

    pub fn setNil(self: *Assembler, dst: u8, a: u8) !void {
        try self.code.alu(.cmp, phys(a), nil);
        try self.code.mov(phys(dst), nil);
        try self.code.cmov(.e, phys(dst), t);
    }

    /// `dst = a op b`, jumping to `overflow`, when there is one, if the
    /// result is past the fixnums.
    pub fn arith(self: *Assembler, op: native.Arith, dst: u8, a: u8, b: u8, overflow: ?u32) !void {
        const d = phys(dst);
        try self.code.mov(d, phys(a));
        switch (op) {
            .add => try self.code.alu(.add, d, phys(b)),
            .sub => try self.code.alu(.sub, d, phys(b)),
            .mul => {
                try self.code.shiftImm(.sar, d, 3);
                try self.code.imul(d, phys(b));
            },
        }
        if (overflow) |label| try self.jcc(.o, label);
    }

    /// Put the single-float in the high half of `src` in `dst`.
    fn unboxFloat(self: *Assembler, dst: x.Xmm, src: u8) !void {
        try self.code.mov(.r10, phys(src));
        try self.code.shiftImm(.shr, .r10, 32);
        try self.code.movdToXmm(dst, .r10);
    }

    /// Set the zero flag when the single-float in the high half of
    /// `src` is zero, ignoring its sign.
    fn testFloatZero(self: *Assembler, src: Reg) !void {
        try self.code.mov(.r15, src);
        try self.code.shiftImm(.shl, .r15, 1);
        try self.code.shiftImm(.shr, .r15, 33);
    }

    /// `dst = a op b` for two single-floats, branching to `slow` when
    /// the result is infinite or not a number, or a product underflowed
    /// to zero.
    pub fn floatArith(self: *Assembler, op: native.Arith, dst: u8, a: u8, b: u8, slow: u32) !void {
        try self.unboxFloat(.xmm0, a);
        try self.unboxFloat(.xmm1, b);
        switch (op) {
            .add => try self.code.addss(.xmm0, .xmm1),
            .sub => try self.code.subss(.xmm0, .xmm1),
            .mul => try self.code.mulss(.xmm0, .xmm1),
        }
        try self.code.movdFromXmm(.r10, .xmm0);
        try self.code.mov(.r15, .r10);
        try self.code.aluImm(.@"and", .r15, 0x7f800000);
        try self.code.aluImm(.cmp, .r15, 0x7f800000);
        try self.jcc(.e, slow);
        if (op == .mul) {
            const done = try self.newLabel();
            try self.code.mov(.r15, .r10);
            try self.code.shiftImm(.shl, .r15, 33);
            try self.jcc(.ne, done);
            try self.testFloatZero(phys(a));
            try self.jcc(.e, done);
            try self.testFloatZero(phys(b));
            try self.jcc(.ne, slow);
            try self.bind(done);
        }
        try self.code.mov(phys(dst), .r10);
        try self.code.shiftImm(.shl, phys(dst), 32);
        try self.code.aluImm(.@"or", phys(dst), offsets.single_float_tag);
    }

    /// `dst = (a c b)` for two single-floats, false when either is not
    /// a number.
    pub fn setFloatCmp(self: *Assembler, dst: u8, c: native.Cond, a: u8, b: u8) !void {
        try self.unboxFloat(.xmm0, a);
        try self.unboxFloat(.xmm1, b);
        switch (c) {
            .lt, .le => try self.code.ucomiss(.xmm1, .xmm0),
            else => try self.code.ucomiss(.xmm0, .xmm1),
        }
        try self.code.mov(phys(dst), nil);
        try self.code.cmov(switch (c) {
            .lt, .gt => .a,
            .le, .ge => .ae,
            else => .e,
        }, phys(dst), t);
        if (c == .eq) try self.code.cmov(.p, phys(dst), nil);
    }

    pub fn arithImm(self: *Assembler, op: native.Arith, dst: u8, a: u8, amount: u12, overflow: ?u32) !void {
        try self.code.mov(phys(dst), phys(a));
        try self.code.aluImm(if (op == .add) .add else .sub, phys(dst), amount);
        if (overflow) |label| try self.jcc(.o, label);
    }

    fn callContext(self: *Assembler, offset: usize) !void {
        try self.code.load(.rax, ctx(offset));
        try self.code.callReg(.rax);
    }

    pub fn callFallback(self: *Assembler, which: u8, count: u8, slot: u32) !void {
        try self.noteFrame();
        try self.code.mov(.rdi, context);
        try self.movImm(.rsi, which);
        try self.code.lea(.rdx, slotMem(slot));
        try self.movImm(.rcx, count);
        try self.callContext(offsets.fallback);
    }

    pub fn callPrimary(self: *Assembler) !void {
        try self.code.mov(.rdi, context);
        try self.callContext(offsets.primary);
    }

    /// Call the function in the cell at `cell` directly when it is
    /// native code taking `argc` arguments, and jump to `slow`
    /// otherwise.
    /// Call the function in `cell` directly when it has native code that
    /// takes `argc` arguments, which are in the slots from `slot`, or go
    /// to `slow`. A tail call moves the arguments to the frame's first
    /// slots and jumps, so the callee's frame replaces this one.
    pub fn callGlobal(self: *Assembler, cell: Ref, argc: u32, slot: u32, slow: u32, tail: ?native.Retarget) !void {
        try self.movRef(.rax, cell);
        try self.code.load(.rax, .{ .base = .rax });
        try self.callLoaded(argc, slot, slow, tail);
    }

    pub fn callValue(self: *Assembler, callee: u8, argc: u32, slot: u32, slow: u32, tail: ?native.Retarget) !void {
        if (phys(callee) != .rax) try self.code.mov(.rax, phys(callee));
        try self.callLoaded(argc, slot, slow, tail);
    }

    fn callLoaded(self: *Assembler, argc: u32, slot: u32, slow: u32, tail: ?native.Retarget) !void {
        try self.code.mov(.r11, .rax);
        try self.code.aluImm(.@"and", .r11, 7);
        try self.code.aluImm(.cmp, .r11, offsets.heap_tag);
        try self.jcc(.ne, slow);
        try self.code.load(.r11, .{ .base = .rax, .disp = -offsets.heap_tag });
        try self.code.aluImm(.@"and", .r11, 0xff);
        try self.code.aluImm(.cmp, .r11, offsets.function_type);
        try self.jcc(.ne, slow);
        try self.code.aluStoreImm(.cmp, .{ .base = .rax, .disp = @as(i32, offsets.function_arity) - offsets.heap_tag }, @intCast(argc));
        try self.jcc(.ne, slow);
        if (tail) |labels| {
            try self.code.load(.r10, ctx(offsets.entry));
            try self.code.alu(.cmp, frame, .r10);
            try self.jcc(.e, labels.entered);
            try self.code.store(.{ .base = frame, .disp = -8 }, .rax);
            try self.bind(labels.replaced);
            try self.code.load(.r11, .{ .base = .rax, .disp = @as(i32, offsets.function_entry) - offsets.heap_tag });
            for (0..argc) |i| {
                try self.loadSlot(native.t2, slot + 1 + @as(u32, @intCast(i)));
                try self.storeSlot(native.t2, @intCast(i));
            }
            try self.leave();
            return self.code.jmpReg(.r11);
        }
        try self.code.load(.r11, .{ .base = .rax, .disp = @as(i32, offsets.function_entry) - offsets.heap_tag });
        try self.code.store(slotMem(slot), .rax);
        const callee_frame: i32 = @intCast((slot + 1) * 8);
        try self.code.aluImm(.add, frame, callee_frame);
        try self.code.callReg(.r11);
    }

    /// Point the frame register back at this frame after a direct call
    /// whose arguments started at `slot`.
    pub fn returnedFrom(self: *Assembler, slot: u32) !void {
        try self.code.aluImm(.sub, frame, @intCast((slot + 1) * 8));
    }

    /// Have the runtime make the frame the VM entered stand for the
    /// function a tail call from it is about to run, which is in rax and
    /// stays there.
    pub fn retarget(self: *Assembler, argc: u32, slot: u32, failed: u32) !void {
        try self.code.store(slotMem(slot), .rax);
        try self.code.mov(.rdi, context);
        try self.code.mov(.rsi, .rax);
        try self.movImm(.rdx, argc);
        try self.callContext(offsets.retarget);
        try self.branchStatus(failed);
        try self.code.load(.rax, slotMem(slot));
    }

    /// Where the next instruction goes, in bytes from the start.
    pub fn position(self: *const Assembler) u32 {
        return @intCast(self.code.bytes.items.len);
    }

    /// Leave the frame pointer and the frame where a runtime entry finds
    /// them.
    fn noteFrame(self: *Assembler) !void {
        try self.code.store(ctx(offsets.fp), .rbp);
        try self.code.store(ctx(offsets.frame), frame);
    }

    /// Call the function in `symbol`'s cell through the runtime, with
    /// the arguments in the slots from `slot`. The slot before them,
    /// which a direct call puts the callee in, gets NIL.
    pub fn callSlow(self: *Assembler, symbol: ?Ref, argc: u32, slot: u32, multiple: bool) !void {
        if (symbol == null) try self.code.load(.rsi, slotMem(slot - 1));
        try self.code.store(slotMem(slot - 1), nil);
        try self.noteFrame();
        try self.code.mov(.rdi, context);
        if (symbol) |sym| try self.movRef(.rsi, sym);
        try self.code.lea(.rdx, slotMem(slot));
        try self.movImm(.rcx, argc);
        try self.movImm(.r8, @intFromBool(multiple));
        try self.callContext(offsets.call);
    }

    pub fn branchStatus(self: *Assembler, label: u32) !void {
        try self.code.@"test"(.rdx, .rdx);
        try self.jcc(.ne, label);
    }

    pub fn branchStatusNotMultiple(self: *Assembler, label: u32) !void {
        try self.code.aluImm(.cmp, .rdx, native.Status.multiple);
        try self.jcc(.ne, label);
    }

    pub fn setReturn(self: *Assembler, src: u8) !void {
        if (phys(src) != .rax) try self.code.mov(.rax, phys(src));
        try self.code.xor32(.rdx, .rdx);
    }

    pub fn fail(self: *Assembler, err: u64) !void {
        try self.code.storeImm(ctx(offsets.err), @intCast(err));
        try self.movImm(.rdx, native.Status.failed);
    }
};
