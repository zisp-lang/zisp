//! Assembler text for the aarch64 instruction words the encoders in
//! aarch64.zig make. A word in any other form is written as `.word`.

const std = @import("std");
const a = @import("aarch64.zig");

const Writer = std.Io.Writer;

fn reg(n: u32) []const u8 {
    return @tagName(@as(a.Reg, @fromBackingInt(@as(u5, @truncate(n)))));
}

/// Register 31 as the stack pointer.
fn regSp(n: u32) []const u8 {
    return if (n & 31 == 31) "sp" else reg(n);
}

fn freg(n: u32) []const u8 {
    return @tagName(@as(a.FReg, @fromBackingInt(@as(u5, @truncate(n)))));
}

fn cond(n: u32) []const u8 {
    return @tagName(@as(a.Cond, @fromBackingInt(@as(u4, @truncate(n)))));
}

fn rd(word: u32) u32 {
    return word & 31;
}

fn rn(word: u32) u32 {
    return word >> 5 & 31;
}

fn rm(word: u32) u32 {
    return word >> 16 & 31;
}

fn signed(field: u32, comptime bits: u16) i32 {
    const Signed = @Int(.signed, bits);
    const Field = @Int(.unsigned, bits);
    return @as(Signed, @bitCast(@as(Field, @truncate(field))));
}

/// The value of a logical immediate's N:immr:imms fields, or null when
/// the fields are reserved.
pub fn bitmaskValue(fields: u13) ?u64 {
    const n_bit: u7 = @intCast(fields >> 12);
    const immr: u6 = @truncate(fields >> 6);
    const imms: u6 = @truncate(fields);
    const combined: u7 = n_bit << 6 | (~imms & 0x3f);
    if (combined < 2) return null;
    const len: u3 = @intCast(6 - @as(u7, @clz(combined)));
    const size: u7 = @as(u7, 1) << len;
    const levels: u6 = @intCast(size - 1);
    if (imms & levels == levels) return null;
    const ones: u7 = @as(u7, imms & levels) + 1;
    const rotate: u7 = immr & levels;
    const size_mask: u64 = if (size == 64) ~@as(u64, 0) else (@as(u64, 1) << @intCast(size)) - 1;
    const run: u64 = (@as(u64, 1) << @intCast(ones)) - 1;
    const element = if (rotate == 0) run else ((run >> @intCast(rotate)) | (run << @intCast(size - rotate))) & size_mask;
    var result: u64 = 0;
    var shift: u8 = 0;
    while (shift < 64) : (shift += size) result |= element << @intCast(shift);
    return result;
}

fn target(w: *Writer, offset: i32) Writer.Error!void {
    if (offset < 0) return w.print(".-{d}", .{-offset});
    try w.print(".+{d}", .{offset});
}

fn memory(w: *Writer, base: u32, offset: i32) Writer.Error!void {
    if (offset == 0) return w.print("[{s}]", .{regSp(base)});
    try w.print("[{s}, #{d}]", .{ regSp(base), offset });
}

/// The byte offset from `word`, an `ldr` of a literal, to the literal,
/// or null when `word` is not one.
pub fn literalOffset(word: u32) ?i32 {
    if (word & 0xFF000000 != 0x58000000) return null;
    return signed(word >> 5, 19) * 4;
}

/// Write the assembler text of `word`.
pub fn write(w: *Writer, word: u32) Writer.Error!void {
    switch (word & 0xFF800000) {
        0xD2800000, 0x92800000, 0xF2800000 => {
            const name = switch (word >> 24) {
                0xD2 => "movz",
                0x92 => "movn",
                else => "movk",
            };
            try w.print("{s} {s}, #0x{x}", .{ name, reg(rd(word)), word >> 5 & 0xffff });
            const hw = word >> 21 & 3;
            if (hw != 0) try w.print(", lsl #{d}", .{hw * 16});
            return;
        },
        0x92000000, 0xB2000000, 0xD2000000, 0xF2000000 => {
            const bits = bitmaskValue(@truncate(word >> 10)) orelse return w.print(".word 0x{x:0>8}", .{word});
            if (word >> 24 == 0xF2 and rd(word) == 31) return w.print("tst {s}, #0x{x}", .{ reg(rn(word)), bits });
            const name = switch (word >> 24) {
                0x92 => "and",
                0xB2 => "orr",
                0xD2 => "eor",
                else => "ands",
            };
            return w.print("{s} {s}, {s}, #0x{x}", .{ name, reg(rd(word)), reg(rn(word)), bits });
        },
        else => {},
    }
    switch (word & 0xFFC00000) {
        0x91000000, 0xB1000000, 0xD1000000, 0xF1000000 => {
            const imm = word >> 10 & 0xfff;
            const sets_flags = word & 0x20000000 != 0;
            const name = switch (word >> 24) {
                0x91 => "add",
                0xB1 => "adds",
                0xD1 => "sub",
                else => "subs",
            };
            if (word >> 24 == 0xF1 and rd(word) == 31) return w.print("cmp {s}, #{d}", .{ regSp(rn(word)), imm });
            const dest = if (sets_flags) reg(rd(word)) else regSp(rd(word));
            return w.print("{s} {s}, {s}, #{d}", .{ name, dest, regSp(rn(word)), imm });
        },
        0xD3400000, 0x93400000 => {
            const immr = word >> 16 & 63;
            const imms = word >> 10 & 63;
            const arithmetic = word >> 24 == 0x93;
            if (imms == 63) return w.print("{s} {s}, {s}, #{d}", .{ if (arithmetic) "asr" else "lsr", reg(rd(word)), reg(rn(word)), immr });
            if (!arithmetic and imms + 1 == immr) return w.print("lsl {s}, {s}, #{d}", .{ reg(rd(word)), reg(rn(word)), 63 - imms });
        },
        0xF9400000, 0xF9000000 => {
            const name = if (word & 0x00400000 != 0) "ldr" else "str";
            try w.print("{s} {s}, ", .{ name, reg(rd(word)) });
            return memory(w, rn(word), @intCast((word >> 10 & 0xfff) * 8));
        },
        0xA8800000, 0xA9000000, 0xA9800000, 0xA8C00000, 0xA9400000, 0xA9C00000 => {
            const name = if (word & 0x00400000 != 0) "ldp" else "stp";
            const offset = signed(word >> 15, 7) * 8;
            try w.print("{s} {s}, {s}, ", .{ name, reg(rd(word)), reg(word >> 10 & 31) });
            return switch (word >> 23 & 3) {
                1 => w.print("[{s}], #{d}", .{ regSp(rn(word)), offset }),
                2 => memory(w, rn(word), offset),
                else => w.print("[{s}, #{d}]!", .{ regSp(rn(word)), offset }),
            };
        },
        else => {},
    }
    switch (word & 0xFFE0FC00) {
        0xAA000000 => if (rn(word) == 31) return w.print("mov {s}, {s}", .{ reg(rd(word)), reg(rm(word)) }),
        0xEA000000 => if (rd(word) == 31) return w.print("tst {s}, {s}", .{ reg(rn(word)), reg(rm(word)) }),
        0xEB000000 => if (rd(word) == 31) return w.print("cmp {s}, {s}", .{ reg(rn(word)), reg(rm(word)) }),
        else => {},
    }
    switch (word & 0xFFE0FC00) {
        0x8B000000, 0xAB000000, 0xCB000000, 0xEB000000, 0x8A000000, 0xAA000000, 0xCA000000, 0x9B007C00, 0x9B407C00, 0x1E202800, 0x1E203800, 0x1E200800 => {
            const name = switch (word & 0xFFE0FC00) {
                0x8B000000 => "add",
                0xAB000000 => "adds",
                0xCB000000 => "sub",
                0xEB000000 => "subs",
                0x8A000000 => "and",
                0xAA000000 => "orr",
                0xCA000000 => "eor",
                0x9B007C00 => "mul",
                0x9B407C00 => "smulh",
                0x1E202800 => "fadd",
                0x1E203800 => "fsub",
                else => "fmul",
            };
            if (word >> 24 == 0x1E) return w.print("{s} {s}, {s}, {s}", .{ name, freg(rd(word)), freg(rn(word)), freg(rm(word)) });
            return w.print("{s} {s}, {s}, {s}", .{ name, reg(rd(word)), reg(rn(word)), reg(rm(word)) });
        },
        else => {},
    }
    switch (word & 0xFFE00C00) {
        0x9A800000 => return w.print("csel {s}, {s}, {s}, {s}", .{ reg(rd(word)), reg(rn(word)), reg(rm(word)), cond(word >> 12) }),
        0x9A800400 => if (rn(word) == 31 and rm(word) == 31) return w.print("cset {s}, {s}", .{ reg(rd(word)), cond(word >> 12 ^ 1) }),
        0xF8400000, 0xF8000000, 0x38400000 => {
            const name = switch (word & 0xFFE00000) {
                0xF8400000 => "ldur",
                0xF8000000 => "stur",
                else => "ldurb",
            };
            const dest = if (word >> 24 == 0x38) wreg(rd(word)) else reg(rd(word));
            return w.print("{s} {s}, [{s}, #{d}]", .{ name, dest, regSp(rn(word)), signed(word >> 12, 9) });
        },
        else => {},
    }
    if (literalOffset(word)) |offset| {
        try w.print("ldr {s}, ", .{reg(rd(word))});
        return target(w, offset);
    }
    switch (word & 0xFC000000) {
        0x14000000, 0x94000000 => {
            try w.print("{s} ", .{if (word >> 26 == 0x25) "bl" else "b"});
            return target(w, signed(word, 26) * 4);
        },
        else => {},
    }
    if (word & 0xFF000010 == 0x54000000) {
        try w.print("b.{s} ", .{cond(word)});
        return target(w, signed(word >> 5, 19) * 4);
    }
    switch (word & 0xFF000000) {
        0xB4000000, 0xB5000000 => {
            try w.print("{s} {s}, ", .{ if (word >> 24 == 0xB5) "cbnz" else "cbz", reg(rd(word)) });
            return target(w, signed(word >> 5, 19) * 4);
        },
        else => {},
    }
    switch (word & 0xFFFFFC1F) {
        0xD65F0000 => if (rn(word) == 30) return w.writeAll("ret"),
        0xD63F0000 => return w.print("blr {s}", .{reg(rn(word))}),
        0xD61F0000 => return w.print("br {s}", .{reg(rn(word))}),
        else => {},
    }
    if (word & 0xFFE0001F == 0xD4200000) return w.print("brk #{d}", .{word >> 5 & 0xffff});
    if (word & 0xFFE0FC1F == 0x1E202000) return w.print("fcmp {s}, {s}", .{ freg(rn(word)), freg(rm(word)) });
    switch (word & 0xFFFFFC00) {
        0x1E270000 => return w.print("fmov {s}, {s}", .{ freg(rd(word)), wreg(rn(word)) }),
        0x1E260000 => return w.print("fmov {s}, {s}", .{ wreg(rd(word)), freg(rn(word)) }),
        else => {},
    }
    try w.print(".word 0x{x:0>8}", .{word});
}

const wreg_names = [32][]const u8{ "w0", "w1", "w2", "w3", "w4", "w5", "w6", "w7", "w8", "w9", "w10", "w11", "w12", "w13", "w14", "w15", "w16", "w17", "w18", "w19", "w20", "w21", "w22", "w23", "w24", "w25", "w26", "w27", "w28", "w29", "w30", "wzr" };

fn wreg(n: u32) []const u8 {
    return wreg_names[n & 31];
}
