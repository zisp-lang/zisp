//! Encoders for the x86_64 instructions native code is made of. Each
//! appends one instruction to `Code`. Branch offsets are in bytes, from
//! the start of the branch. Operands are 64 bits wide unless the name
//! says otherwise.

const std = @import("std");

pub const Reg = enum(u4) {
    rax,
    rcx,
    rdx,
    rbx,
    rsp,
    rbp,
    rsi,
    rdi,
    r8,
    r9,
    r10,
    r11,
    r12,
    r13,
    r14,
    r15,

    fn low(self: Reg) u3 {
        return @truncate(@backingInt(self));
    }

    fn extended(self: Reg) bool {
        return @backingInt(self) >= 8;
    }
};

pub const Xmm = enum(u4) {
    xmm0,
    xmm1,
    xmm2,
    xmm3,
    xmm4,
    xmm5,
    xmm6,
    xmm7,
    xmm8,
    xmm9,
    xmm10,
    xmm11,
    xmm12,
    xmm13,
    xmm14,
    xmm15,

    fn reg(self: Xmm) Reg {
        return @fromBackingInt(@backingInt(self));
    }
};

/// The memory at `base` plus `disp`.
pub const Mem = struct { base: Reg, disp: i32 = 0 };

pub const Cond = enum(u4) { o, no, b, ae, e, ne, be, a, s, ns, p, np, l, ge, le, g };

/// The operations that share the `add` encodings, by their /digit.
pub const Alu = enum(u3) { add = 0, @"or" = 1, @"and" = 4, sub = 5, xor = 6, cmp = 7 };

pub const Shift = enum(u3) { shl = 4, shr = 5, sar = 7 };

pub const Code = struct {
    bytes: std.ArrayListUnmanaged(u8) = .empty,
    allocator: std.mem.Allocator,

    pub fn deinit(self: *Code) void {
        self.bytes.deinit(self.allocator);
    }

    fn byte(self: *Code, value: u8) !void {
        try self.bytes.append(self.allocator, value);
    }

    fn int(self: *Code, comptime T: type, value: T) !void {
        var buffer: [@sizeOf(T)]u8 = undefined;
        std.mem.writeInt(T, &buffer, value, .little);
        try self.bytes.appendSlice(self.allocator, &buffer);
    }

    /// A REX prefix, left out when it would be 0x40.
    fn rex(self: *Code, w: bool, reg: Reg, base: Reg) !void {
        const value: u8 = 0x40 | @as(u8, @intFromBool(w)) << 3 | @as(u8, @intFromBool(reg.extended())) << 2 | @intFromBool(base.extended());
        if (value != 0x40) try self.byte(value);
    }

    fn modrmReg(self: *Code, reg: u3, rm: Reg) !void {
        try self.byte(0xC0 | @as(u8, reg) << 3 | rm.low());
    }

    fn modrmMem(self: *Code, reg: u3, mem: Mem) !void {
        const needs_sib = mem.base.low() == Reg.rsp.low();
        const short = std.math.cast(i8, mem.disp);
        const mode: u8 = if (mem.disp == 0 and mem.base.low() != Reg.rbp.low()) 0 else if (short != null) 1 else 2;
        try self.byte(mode << 6 | @as(u8, reg) << 3 | mem.base.low());
        if (needs_sib) try self.byte(0x24);
        switch (mode) {
            1 => try self.int(i8, short.?),
            2 => try self.int(i32, mem.disp),
            else => {},
        }
    }

    fn regReg(self: *Code, opcode: u8, reg: Reg, rm: Reg) !void {
        try self.rex(true, reg, rm);
        try self.byte(opcode);
        try self.modrmReg(reg.low(), rm);
    }

    fn regMem(self: *Code, opcode: u8, reg: Reg, mem: Mem) !void {
        try self.rex(true, reg, mem.base);
        try self.byte(opcode);
        try self.modrmMem(reg.low(), mem);
    }

    pub fn push(self: *Code, reg: Reg) !void {
        try self.rex(false, .rax, reg);
        try self.byte(0x50 | @as(u8, reg.low()));
    }

    pub fn pop(self: *Code, reg: Reg) !void {
        try self.rex(false, .rax, reg);
        try self.byte(0x58 | @as(u8, reg.low()));
    }

    pub fn mov(self: *Code, dst: Reg, src: Reg) !void {
        try self.regReg(0x89, src, dst);
    }

    pub fn load(self: *Code, dst: Reg, mem: Mem) !void {
        try self.regMem(0x8B, dst, mem);
    }

    pub fn store(self: *Code, mem: Mem, src: Reg) !void {
        try self.regMem(0x89, src, mem);
    }

    /// `mov dst, imm`, sign-extended from 32 bits.
    pub fn movImm(self: *Code, dst: Reg, imm: i32) !void {
        try self.rex(true, .rax, dst);
        try self.byte(0xC7);
        try self.modrmReg(0, dst);
        try self.int(i32, imm);
    }

    /// `movabs dst, imm`.
    pub fn movImm64(self: *Code, dst: Reg, imm: u64) !void {
        try self.rex(true, .rax, dst);
        try self.byte(0xB8 | @as(u8, dst.low()));
        try self.int(u64, imm);
    }

    /// `mov dst32, imm`, which zeroes the high 32 bits.
    pub fn movImm32(self: *Code, dst: Reg, imm: u32) !void {
        try self.rex(false, .rax, dst);
        try self.byte(0xB8 | @as(u8, dst.low()));
        try self.int(u32, imm);
    }

    /// `mov qword [mem], imm`, sign-extended from 32 bits.
    pub fn storeImm(self: *Code, mem: Mem, imm: i32) !void {
        try self.rex(true, .rax, mem.base);
        try self.byte(0xC7);
        try self.modrmMem(0, mem);
        try self.int(i32, imm);
    }

    pub fn lea(self: *Code, dst: Reg, mem: Mem) !void {
        try self.regMem(0x8D, dst, mem);
    }

    pub fn alu(self: *Code, op: Alu, dst: Reg, src: Reg) !void {
        try self.regReg(@as(u8, @backingInt(op)) << 3 | 0x01, src, dst);
    }

    /// `op dst, [mem]`.
    pub fn aluLoad(self: *Code, op: Alu, dst: Reg, mem: Mem) !void {
        try self.regMem(@as(u8, @backingInt(op)) << 3 | 0x03, dst, mem);
    }

    pub fn aluImm(self: *Code, op: Alu, dst: Reg, imm: i32) !void {
        const short = std.math.cast(i8, imm);
        if (short == null and dst == .rax) {
            try self.rex(true, .rax, .rax);
            try self.byte(@as(u8, @backingInt(op)) << 3 | 0x05);
            return self.int(i32, imm);
        }
        try self.rex(true, .rax, dst);
        try self.byte(if (short != null) 0x83 else 0x81);
        try self.modrmReg(@backingInt(op), dst);
        if (short) |s| try self.int(i8, s) else try self.int(i32, imm);
    }

    /// `op qword [mem], imm`.
    pub fn aluStoreImm(self: *Code, op: Alu, mem: Mem, imm: i32) !void {
        const short = std.math.cast(i8, imm);
        try self.rex(true, .rax, mem.base);
        try self.byte(if (short != null) 0x83 else 0x81);
        try self.modrmMem(@backingInt(op), mem);
        if (short) |s| try self.int(i8, s) else try self.int(i32, imm);
    }

    /// `xor dst32, src32`, which zeroes the high 32 bits.
    pub fn xor32(self: *Code, dst: Reg, src: Reg) !void {
        try self.rex(false, src, dst);
        try self.byte(0x31);
        try self.modrmReg(src.low(), dst);
    }

    pub fn @"test"(self: *Code, a: Reg, b: Reg) !void {
        try self.regReg(0x85, b, a);
    }

    pub fn testImm(self: *Code, reg: Reg, imm: i32) !void {
        try self.rex(true, .rax, reg);
        if (reg == .rax) {
            try self.byte(0xA9);
        } else {
            try self.byte(0xF7);
            try self.modrmReg(0, reg);
        }
        try self.int(i32, imm);
    }

    pub fn shiftImm(self: *Code, op: Shift, reg: Reg, count: u6) !void {
        try self.rex(true, .rax, reg);
        try self.byte(if (count == 1) 0xD1 else 0xC1);
        try self.modrmReg(@backingInt(op), reg);
        if (count != 1) try self.byte(count);
    }

    pub fn imul(self: *Code, dst: Reg, src: Reg) !void {
        try self.rex(true, dst, src);
        try self.bytes.appendSlice(self.allocator, &.{ 0x0F, 0xAF });
        try self.modrmReg(dst.low(), src);
    }

    pub fn cmov(self: *Code, cond: Cond, dst: Reg, src: Reg) !void {
        try self.rex(true, dst, src);
        try self.bytes.appendSlice(self.allocator, &.{ 0x0F, 0x40 | @as(u8, @backingInt(cond)) });
        try self.modrmReg(dst.low(), src);
    }

    pub fn jmp(self: *Code, offset: i32) !void {
        try self.byte(0xE9);
        try self.int(i32, offset - 5);
    }

    pub fn jcc(self: *Code, cond: Cond, offset: i32) !void {
        try self.bytes.appendSlice(self.allocator, &.{ 0x0F, 0x80 | @as(u8, @backingInt(cond)) });
        try self.int(i32, offset - 6);
    }

    pub fn call(self: *Code, offset: i32) !void {
        try self.byte(0xE8);
        try self.int(i32, offset - 5);
    }

    pub fn callReg(self: *Code, reg: Reg) !void {
        try self.rex(false, .rax, reg);
        try self.byte(0xFF);
        try self.modrmReg(2, reg);
    }

    pub fn jmpReg(self: *Code, reg: Reg) !void {
        try self.rex(false, .rax, reg);
        try self.byte(0xFF);
        try self.modrmReg(4, reg);
    }

    pub fn ret(self: *Code) !void {
        try self.byte(0xC3);
    }

    /// `movd dst, src32`.
    pub fn movdToXmm(self: *Code, dst: Xmm, src: Reg) !void {
        try self.byte(0x66);
        try self.rex(false, dst.reg(), src);
        try self.bytes.appendSlice(self.allocator, &.{ 0x0F, 0x6E });
        try self.modrmReg(dst.reg().low(), src);
    }

    /// `movd dst32, src`.
    pub fn movdFromXmm(self: *Code, dst: Reg, src: Xmm) !void {
        try self.byte(0x66);
        try self.rex(false, src.reg(), dst);
        try self.bytes.appendSlice(self.allocator, &.{ 0x0F, 0x7E });
        try self.modrmReg(src.reg().low(), dst);
    }

    fn scalar(self: *Code, opcode: u8, dst: Xmm, src: Xmm) !void {
        try self.byte(0xF3);
        try self.rex(false, dst.reg(), src.reg());
        try self.bytes.appendSlice(self.allocator, &.{ 0x0F, opcode });
        try self.modrmReg(dst.reg().low(), src.reg());
    }

    pub fn addss(self: *Code, dst: Xmm, src: Xmm) !void {
        try self.scalar(0x58, dst, src);
    }

    pub fn subss(self: *Code, dst: Xmm, src: Xmm) !void {
        try self.scalar(0x5C, dst, src);
    }

    pub fn mulss(self: *Code, dst: Xmm, src: Xmm) !void {
        try self.scalar(0x59, dst, src);
    }

    pub fn ucomiss(self: *Code, a: Xmm, b: Xmm) !void {
        try self.rex(false, a.reg(), b.reg());
        try self.bytes.appendSlice(self.allocator, &.{ 0x0F, 0x2E });
        try self.modrmReg(a.reg().low(), b.reg());
    }
};
