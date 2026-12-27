//! Encoders for the aarch64 instructions native code is made of. Each
//! returns one instruction word. Branch offsets are in bytes, from the
//! start of the branch.

const std = @import("std");

/// A general register. Number 31 is the stack pointer where an
/// instruction takes `sp` there, and the zero register elsewhere.
pub const Reg = enum(u5) {
    x0,
    x1,
    x2,
    x3,
    x4,
    x5,
    x6,
    x7,
    x8,
    x9,
    x10,
    x11,
    x12,
    x13,
    x14,
    x15,
    x16,
    x17,
    x18,
    x19,
    x20,
    x21,
    x22,
    x23,
    x24,
    x25,
    x26,
    x27,
    x28,
    x29,
    x30,
    xzr,

    pub const sp: Reg = .xzr;
    pub const fp: Reg = .x29;
    pub const lr: Reg = .x30;

    fn n(self: Reg) u32 {
        return @backingInt(self);
    }
};

/// A single-precision floating-point register.
pub const FReg = enum(u5) {
    s0,
    s1,
    s2,
    s3,
    s4,
    s5,
    s6,
    s7,
    s8,
    s9,
    s10,
    s11,
    s12,
    s13,
    s14,
    s15,
    s16,
    s17,
    s18,
    s19,
    s20,
    s21,
    s22,
    s23,
    s24,
    s25,
    s26,
    s27,
    s28,
    s29,
    s30,
    s31,

    fn n(self: FReg) u32 {
        return @backingInt(self);
    }
};

pub const Cond = enum(u4) {
    eq,
    ne,
    hs,
    lo,
    mi,
    pl,
    vs,
    vc,
    hi,
    ls,
    ge,
    lt,
    gt,
    le,
    al,
    nv,

    pub fn invert(self: Cond) Cond {
        return @fromBackingInt(@backingInt(self) ^ 1);
    }
};

fn dataRegs(base: u32, rd: Reg, rn: Reg, rm: Reg) u32 {
    return base | rm.n() << 16 | rn.n() << 5 | rd.n();
}

fn wide(base: u32, rd: Reg, imm: u16, hw: u2) u32 {
    return base | @as(u32, hw) << 21 | @as(u32, imm) << 5 | rd.n();
}

/// `movz rd, #imm, lsl #(16 * hw)`.
pub fn movz(rd: Reg, imm: u16, hw: u2) u32 {
    return wide(0xD2800000, rd, imm, hw);
}

/// `movn rd, #imm, lsl #(16 * hw)`.
pub fn movn(rd: Reg, imm: u16, hw: u2) u32 {
    return wide(0x92800000, rd, imm, hw);
}

/// `movk rd, #imm, lsl #(16 * hw)`.
pub fn movk(rd: Reg, imm: u16, hw: u2) u32 {
    return wide(0xF2800000, rd, imm, hw);
}

/// `mov rd, rm`, for registers other than `sp`.
pub fn mov(rd: Reg, rm: Reg) u32 {
    return dataRegs(0xAA000000, rd, .xzr, rm);
}

fn arithImm(base: u32, rd: Reg, rn: Reg, imm: u12) u32 {
    return base | @as(u32, imm) << 10 | rn.n() << 5 | rd.n();
}

pub fn addImm(rd: Reg, rn: Reg, imm: u12) u32 {
    return arithImm(0x91000000, rd, rn, imm);
}

pub fn addsImm(rd: Reg, rn: Reg, imm: u12) u32 {
    return arithImm(0xB1000000, rd, rn, imm);
}

pub fn subImm(rd: Reg, rn: Reg, imm: u12) u32 {
    return arithImm(0xD1000000, rd, rn, imm);
}

pub fn subsImm(rd: Reg, rn: Reg, imm: u12) u32 {
    return arithImm(0xF1000000, rd, rn, imm);
}

pub fn cmpImm(rn: Reg, imm: u12) u32 {
    return subsImm(.xzr, rn, imm);
}

pub fn add(rd: Reg, rn: Reg, rm: Reg) u32 {
    return dataRegs(0x8B000000, rd, rn, rm);
}

pub fn adds(rd: Reg, rn: Reg, rm: Reg) u32 {
    return dataRegs(0xAB000000, rd, rn, rm);
}

pub fn sub(rd: Reg, rn: Reg, rm: Reg) u32 {
    return dataRegs(0xCB000000, rd, rn, rm);
}

pub fn subs(rd: Reg, rn: Reg, rm: Reg) u32 {
    return dataRegs(0xEB000000, rd, rn, rm);
}

pub fn cmp(rn: Reg, rm: Reg) u32 {
    return subs(.xzr, rn, rm);
}

pub fn @"and"(rd: Reg, rn: Reg, rm: Reg) u32 {
    return dataRegs(0x8A000000, rd, rn, rm);
}

pub fn orr(rd: Reg, rn: Reg, rm: Reg) u32 {
    return dataRegs(0xAA000000, rd, rn, rm);
}

pub fn eor(rd: Reg, rn: Reg, rm: Reg) u32 {
    return dataRegs(0xCA000000, rd, rn, rm);
}

pub fn tst(rn: Reg, rm: Reg) u32 {
    return dataRegs(0xEA000000, .xzr, rn, rm);
}

/// The N:immr:imms fields of `bits` as a logical immediate: a run of
/// ones, rotated, repeated in elements of 2 to 64 bits. Null when
/// `bits` has no such form.
pub fn bitmask(bits: u64) ?u13 {
    if (bits == 0 or bits == ~@as(u64, 0)) return null;
    var size: u7 = 64;
    while (size > 2) {
        const half = size / 2;
        const half_mask = (@as(u64, 1) << @intCast(half)) - 1;
        if (bits & half_mask != (bits >> @intCast(half)) & half_mask) break;
        size = half;
    }
    const size_mask: u64 = if (size == 64) ~@as(u64, 0) else (@as(u64, 1) << @intCast(size)) - 1;
    const element = bits & size_mask;
    const ones: u7 = @popCount(element);
    const run: u64 = (@as(u64, 1) << @intCast(ones)) - 1;
    var immr: u7 = 0;
    while (immr < size) : (immr += 1) {
        const rotated = if (immr == 0) run else ((run >> @intCast(immr)) | (run << @intCast(size - immr))) & size_mask;
        if (rotated == element) break;
    } else return null;
    const imms: u13 = (~(@as(u13, size) * 2 - 1) & 0x3f) | (ones - 1);
    const n_bit: u13 = if (size == 64) 1 else 0;
    return n_bit << 12 | @as(u13, immr) << 6 | imms;
}

fn logicalImm(base: u32, rd: Reg, rn: Reg, bits: u64) ?u32 {
    const fields = bitmask(bits) orelse return null;
    return base | @as(u32, fields) << 10 | rn.n() << 5 | rd.n();
}

pub fn andImm(rd: Reg, rn: Reg, bits: u64) ?u32 {
    return logicalImm(0x92000000, rd, rn, bits);
}

pub fn orrImm(rd: Reg, rn: Reg, bits: u64) ?u32 {
    return logicalImm(0xB2000000, rd, rn, bits);
}

pub fn eorImm(rd: Reg, rn: Reg, bits: u64) ?u32 {
    return logicalImm(0xD2000000, rd, rn, bits);
}

pub fn tstImm(rn: Reg, bits: u64) ?u32 {
    return logicalImm(0xF2000000, .xzr, rn, bits);
}

fn bitfield(base: u32, rd: Reg, rn: Reg, immr: u6, imms: u6) u32 {
    return base | @as(u32, immr) << 16 | @as(u32, imms) << 10 | rn.n() << 5 | rd.n();
}

pub fn lslImm(rd: Reg, rn: Reg, shift: u6) u32 {
    return bitfield(0xD3400000, rd, rn, @truncate(64 - @as(u7, shift)), 63 - shift);
}

pub fn lsrImm(rd: Reg, rn: Reg, shift: u6) u32 {
    return bitfield(0xD3400000, rd, rn, shift, 63);
}

pub fn asrImm(rd: Reg, rn: Reg, shift: u6) u32 {
    return bitfield(0x93400000, rd, rn, shift, 63);
}

pub fn mul(rd: Reg, rn: Reg, rm: Reg) u32 {
    return dataRegs(0x9B007C00, rd, rn, rm);
}

pub fn smulh(rd: Reg, rn: Reg, rm: Reg) u32 {
    return dataRegs(0x9B407C00, rd, rn, rm);
}

pub fn csel(rd: Reg, rn: Reg, rm: Reg, cond: Cond) u32 {
    return dataRegs(0x9A800000, rd, rn, rm) | @as(u32, @backingInt(cond)) << 12;
}

/// `cset rd, cond`: 1 when `cond` holds, else 0.
pub fn cset(rd: Reg, cond: Cond) u32 {
    return dataRegs(0x9A800400, rd, .xzr, .xzr) | @as(u32, @backingInt(cond.invert())) << 12;
}

/// `ldr rt, [rn, #offset]`, with `offset` a multiple of 8.
pub fn ldr(rt: Reg, rn: Reg, offset: u15) u32 {
    std.debug.assert(offset % 8 == 0);
    return 0xF9400000 | @as(u32, offset / 8) << 10 | rn.n() << 5 | rt.n();
}

/// `str rt, [rn, #offset]`, with `offset` a multiple of 8.
pub fn str(rt: Reg, rn: Reg, offset: u15) u32 {
    std.debug.assert(offset % 8 == 0);
    return 0xF9000000 | @as(u32, offset / 8) << 10 | rn.n() << 5 | rt.n();
}

/// `ldur rt, [rn, #offset]`: a load at any byte offset in -256..255.
pub fn ldur(rt: Reg, rn: Reg, offset: i9) u32 {
    return 0xF8400000 | @as(u32, @as(u9, @bitCast(offset))) << 12 | rn.n() << 5 | rt.n();
}

/// `stur rt, [rn, #offset]`: a store at any byte offset in -256..255.
pub fn stur(rt: Reg, rn: Reg, offset: i9) u32 {
    return 0xF8000000 | @as(u32, @as(u9, @bitCast(offset))) << 12 | rn.n() << 5 | rt.n();
}

/// `ldurb wt, [rn, #offset]`: the byte at any offset in -256..255, zero
/// extended.
pub fn ldurb(rt: Reg, rn: Reg, offset: i9) u32 {
    return 0x38400000 | @as(u32, @as(u9, @bitCast(offset))) << 12 | rn.n() << 5 | rt.n();
}

/// `ldr rt, label`: the word at `offset` bytes from the instruction.
pub fn ldrLiteral(rt: Reg, offset: i32) u32 {
    return 0x58000000 | words(offset, 19) << 5 | rt.n();
}

pub const Index = enum { offset, pre, post };

fn pair(base: u32, index: Index, rt: Reg, rt2: Reg, rn: Reg, offset: i10) u32 {
    std.debug.assert(@mod(offset, 8) == 0);
    const mode: u32 = switch (index) {
        .post => 0x00800000,
        .offset => 0x01000000,
        .pre => 0x01800000,
    };
    const scaled: u7 = @bitCast(@as(i7, @intCast(@divExact(offset, 8))));
    return base | mode | @as(u32, scaled) << 15 | rt2.n() << 10 | rn.n() << 5 | rt.n();
}

/// `stp rt, rt2, [rn, #offset]`, `[rn, #offset]!` for `.pre`, or
/// `[rn], #offset` for `.post`.
pub fn stp(index: Index, rt: Reg, rt2: Reg, rn: Reg, offset: i10) u32 {
    return pair(0xA8000000, index, rt, rt2, rn, offset);
}

/// `ldp`, with the addressing of `stp`.
pub fn ldp(index: Index, rt: Reg, rt2: Reg, rn: Reg, offset: i10) u32 {
    return pair(0xA8400000, index, rt, rt2, rn, offset);
}

fn words(offset: i32, comptime bits: u16) u32 {
    const Field = @Int(.unsigned, bits);
    const Signed = @Int(.signed, bits);
    return @as(Field, @bitCast(@as(Signed, @intCast(@divExact(offset, 4)))));
}

pub fn b(offset: i32) u32 {
    return 0x14000000 | words(offset, 26);
}

pub fn bl(offset: i32) u32 {
    return 0x94000000 | words(offset, 26);
}

pub fn bCond(cond: Cond, offset: i32) u32 {
    return 0x54000000 | words(offset, 19) << 5 | @backingInt(cond);
}

pub fn cbz(rt: Reg, offset: i32) u32 {
    return 0xB4000000 | words(offset, 19) << 5 | rt.n();
}

pub fn cbnz(rt: Reg, offset: i32) u32 {
    return 0xB5000000 | words(offset, 19) << 5 | rt.n();
}

pub fn ret() u32 {
    return 0xD65F0000 | Reg.lr.n() << 5;
}

pub fn blr(rn: Reg) u32 {
    return 0xD63F0000 | rn.n() << 5;
}

pub fn br(rn: Reg) u32 {
    return 0xD61F0000 | rn.n() << 5;
}

pub fn brk(imm: u16) u32 {
    return 0xD4200000 | @as(u32, imm) << 5;
}

fn floatRegs(base: u32, rd: FReg, rn: FReg, rm: FReg) u32 {
    return base | rm.n() << 16 | rn.n() << 5 | rd.n();
}

pub fn fadd(rd: FReg, rn: FReg, rm: FReg) u32 {
    return floatRegs(0x1E202800, rd, rn, rm);
}

pub fn fsub(rd: FReg, rn: FReg, rm: FReg) u32 {
    return floatRegs(0x1E203800, rd, rn, rm);
}

pub fn fmul(rd: FReg, rn: FReg, rm: FReg) u32 {
    return floatRegs(0x1E200800, rd, rn, rm);
}

pub fn fcmp(rn: FReg, rm: FReg) u32 {
    return 0x1E202000 | rm.n() << 16 | rn.n() << 5;
}

/// `fmov sd, wn`: the low 32 bits of `rn` as a single-float.
pub fn fmovToFloat(rd: FReg, rn: Reg) u32 {
    return 0x1E270000 | rn.n() << 5 | rd.n();
}

/// `fmov wd, sn`: the bits of `rn` in the low 32 bits of `rd`, the
/// high 32 bits zero.
pub fn fmovFromFloat(rd: Reg, rn: FReg) u32 {
    return 0x1E260000 | rn.n() << 5 | rd.n();
}
