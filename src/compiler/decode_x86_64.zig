//! Assembler text, in Intel syntax, for the x86_64 instructions the
//! encoders in x86_64.zig make. A byte that starts any other form is
//! written as `.byte`.

const std = @import("std");
const x = @import("x86_64.zig");

const Writer = std.Io.Writer;

const names32 = [16][]const u8{ "eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi", "r8d", "r9d", "r10d", "r11d", "r12d", "r13d", "r14d", "r15d" };

fn reg64(n: u4) []const u8 {
    return @tagName(@as(x.Reg, @fromBackingInt(n)));
}

fn xmm(n: u4) []const u8 {
    return @tagName(@as(x.Xmm, @fromBackingInt(n)));
}

/// The operand a ModRM byte names in its r/m field: a register, or the
/// memory at a base register plus a displacement.
const Operand = union(enum) {
    reg: u4,
    mem: x.Mem,

    fn write(self: Operand, w: *Writer) Writer.Error!void {
        switch (self) {
            .reg => |n| try w.writeAll(reg64(n)),
            .mem => |m| {
                try w.print("[{s}", .{reg64(@backingInt(m.base))});
                if (m.disp > 0) try w.print(" + {d}", .{m.disp});
                if (m.disp < 0) try w.print(" - {d}", .{-@as(i64, m.disp)});
                try w.writeByte(']');
            },
        }
    }
};

/// The bytes of one instruction, read from the front.
const Reader = struct {
    bytes: []const u8,
    at: usize = 0,
    rex: u8 = 0,

    fn byte(self: *Reader) ?u8 {
        if (self.at >= self.bytes.len) return null;
        defer self.at += 1;
        return self.bytes[self.at];
    }

    fn int(self: *Reader, comptime T: type) ?T {
        if (self.at + @sizeOf(T) > self.bytes.len) return null;
        defer self.at += @sizeOf(T);
        return std.mem.readInt(T, self.bytes[self.at..][0..@sizeOf(T)], .little);
    }

    fn wide(self: *const Reader) bool {
        return self.rex & 8 != 0;
    }

    /// The reg field and the r/m operand of the ModRM byte and what
    /// follows it.
    fn modrm(self: *Reader) ?struct { u4, Operand } {
        const value = self.byte() orelse return null;
        const reg_field: u4 = @intCast((value >> 3 & 7) | (self.rex & 4) << 1);
        const low: u4 = @intCast(value & 7);
        const base: u4 = low | @as(u4, @intCast(self.rex & 1)) << 3;
        const mode = value >> 6;
        if (mode == 3) return .{ reg_field, .{ .reg = base } };
        if (low == 4 and self.byte() != 0x24) return null;
        if (mode == 0 and low == 5) return null;
        const disp: i32 = switch (mode) {
            0 => 0,
            1 => self.int(i8) orelse return null,
            else => self.int(i32) orelse return null,
        };
        return .{ reg_field, .{ .mem = .{ .base = @fromBackingInt(base), .disp = disp } } };
    }
};

const alu_names = [8]?[]const u8{ "add", "or", null, null, "and", "sub", "xor", "cmp" };
const shift_names = [8]?[]const u8{ null, null, null, null, "shl", "shr", null, "sar" };

fn condName(n: u8) []const u8 {
    return @tagName(@as(x.Cond, @fromBackingInt(@as(u4, @truncate(n)))));
}

fn target(w: *Writer, offset: i64) Writer.Error!void {
    if (offset < 0) return w.print(".-{d}", .{-offset});
    try w.print(".+{d}", .{offset});
}

/// Write the assembler text of the instruction at the start of `bytes`,
/// and return how many bytes it takes.
pub fn write(w: *Writer, bytes: []const u8) Writer.Error!usize {
    var scratch: [80]u8 = undefined;
    var text: Writer = .fixed(&scratch);
    var r: Reader = .{ .bytes = bytes };
    if (decode(&text, &r)) |_| {
        try w.writeAll(text.buffered());
        return r.at;
    } else |_| {}
    try w.print(".byte 0x{x:0>2}", .{bytes[0]});
    return 1;
}

const DecodeError = Writer.Error || error{UnknownInstruction};

fn decode(w: *Writer, r: *Reader) DecodeError!void {
    var prefix: u8 = 0;
    var first = r.byte() orelse return error.UnknownInstruction;
    if (first == 0x66 or first == 0xF3) {
        prefix = first;
        first = r.byte() orelse return error.UnknownInstruction;
    }
    if (first & 0xF0 == 0x40) {
        r.rex = first;
        first = r.byte() orelse return error.UnknownInstruction;
    }
    const low3: u4 = @intCast(first & 7);
    const b_reg: u4 = low3 | @as(u4, @intCast(r.rex & 1)) << 3;
    if (prefix != 0 and first != 0x0F) return error.UnknownInstruction;
    switch (first) {
        0x50...0x57 => return w.print("push {s}", .{reg64(b_reg)}),
        0x58...0x5F => return w.print("pop {s}", .{reg64(b_reg)}),
        0xB8...0xBF => {
            if (r.wide()) return w.print("movabs {s}, 0x{x}", .{ reg64(b_reg), r.int(u64) orelse return error.UnknownInstruction });
            return w.print("mov {s}, {d}", .{ names32[b_reg], r.int(u32) orelse return error.UnknownInstruction });
        },
        0xC3 => return w.writeAll("ret"),
        0xE8, 0xE9 => {
            const rel = r.int(i32) orelse return error.UnknownInstruction;
            try w.writeAll(if (first == 0xE8) "call " else "jmp ");
            return target(w, @as(i64, rel) + @as(i64, @intCast(r.at)));
        },
        0x0F => return decodeTwoByte(w, r, prefix),
        else => {},
    }
    if (first == 0x31 and !r.wide()) {
        const reg_field, const rm = r.modrm() orelse return error.UnknownInstruction;
        if (rm != .reg) return error.UnknownInstruction;
        return w.print("xor {s}, {s}", .{ names32[rm.reg], names32[reg_field] });
    }
    if (first == 0xFF) {
        const digit, const rm = r.modrm() orelse return error.UnknownInstruction;
        if (rm != .reg or r.wide()) return error.UnknownInstruction;
        const name = switch (digit & 7) {
            2 => "call",
            4 => "jmp",
            else => return error.UnknownInstruction,
        };
        return w.print("{s} {s}", .{ name, reg64(rm.reg) });
    }
    if (!r.wide()) return error.UnknownInstruction;
    switch (first) {
        0x89, 0x8B, 0x8D, 0x85 => {
            const reg_field, const rm = r.modrm() orelse return error.UnknownInstruction;
            switch (first) {
                0x89 => {
                    try w.writeAll("mov ");
                    try memoryOrReg(w, rm);
                    return w.print(", {s}", .{reg64(reg_field)});
                },
                0x85 => {
                    if (rm != .reg) return error.UnknownInstruction;
                    return w.print("test {s}, {s}", .{ reg64(rm.reg), reg64(reg_field) });
                },
                else => {
                    if (rm != .mem) return error.UnknownInstruction;
                    try w.print("{s} {s}, ", .{ if (first == 0x8B) "mov" else "lea", reg64(reg_field) });
                    if (first == 0x8B) try w.writeAll("qword ptr ");
                    return rm.write(w);
                },
            }
        },
        0x01, 0x09, 0x21, 0x29, 0x31, 0x39 => {
            const reg_field, const rm = r.modrm() orelse return error.UnknownInstruction;
            if (rm != .reg) return error.UnknownInstruction;
            return w.print("{s} {s}, {s}", .{ alu_names[first >> 3].?, reg64(rm.reg), reg64(reg_field) });
        },
        0x03, 0x0B, 0x23, 0x2B, 0x33, 0x3B => {
            const reg_field, const rm = r.modrm() orelse return error.UnknownInstruction;
            if (rm != .mem) return error.UnknownInstruction;
            try w.print("{s} {s}, qword ptr ", .{ alu_names[first >> 3].?, reg64(reg_field) });
            return rm.write(w);
        },
        0x05, 0x0D, 0x25, 0x2D, 0x35, 0x3D => return w.print("{s} rax, {d}", .{ alu_names[first >> 3].?, r.int(i32) orelse return error.UnknownInstruction }),
        0xA9 => return w.print("test rax, {d}", .{r.int(i32) orelse return error.UnknownInstruction}),
        0x81, 0x83, 0xC7, 0xF7 => {
            const digit, const rm = r.modrm() orelse return error.UnknownInstruction;
            const name = switch (first) {
                0xC7 => if (digit & 7 == 0) "mov" else return error.UnknownInstruction,
                0xF7 => if (digit & 7 == 0 and rm == .reg) "test" else return error.UnknownInstruction,
                else => alu_names[digit & 7] orelse return error.UnknownInstruction,
            };
            const imm: i32 = if (first == 0x83) (r.int(i8) orelse return error.UnknownInstruction) else (r.int(i32) orelse return error.UnknownInstruction);
            try w.print("{s} ", .{name});
            try memoryOrReg(w, rm);
            return w.print(", {d}", .{imm});
        },
        0xC1, 0xD1 => {
            const digit, const rm = r.modrm() orelse return error.UnknownInstruction;
            if (rm != .reg) return error.UnknownInstruction;
            const name = shift_names[digit & 7] orelse return error.UnknownInstruction;
            const count: u8 = if (first == 0xD1) 1 else r.byte() orelse return error.UnknownInstruction;
            return w.print("{s} {s}, {d}", .{ name, reg64(rm.reg), count });
        },
        else => return error.UnknownInstruction,
    }
}

fn memoryOrReg(w: *Writer, rm: Operand) Writer.Error!void {
    if (rm == .mem) try w.writeAll("qword ptr ");
    try rm.write(w);
}

fn decodeTwoByte(w: *Writer, r: *Reader, prefix: u8) DecodeError!void {
    const second = r.byte() orelse return error.UnknownInstruction;
    if (second & 0xF0 == 0x80 and prefix == 0 and r.rex == 0) {
        const rel = r.int(i32) orelse return error.UnknownInstruction;
        try w.print("j{s} ", .{condName(second)});
        return target(w, @as(i64, rel) + @as(i64, @intCast(r.at)));
    }
    const reg_field, const rm = r.modrm() orelse return error.UnknownInstruction;
    if (rm != .reg) return error.UnknownInstruction;
    switch (prefix) {
        0x66 => {
            if (r.wide()) return error.UnknownInstruction;
            return switch (second) {
                0x6E => w.print("movd {s}, {s}", .{ xmm(reg_field), names32[rm.reg] }),
                0x7E => w.print("movd {s}, {s}", .{ names32[rm.reg], xmm(reg_field) }),
                else => error.UnknownInstruction,
            };
        },
        0xF3 => {
            if (r.wide()) return error.UnknownInstruction;
            const name = switch (second) {
                0x58 => "addss",
                0x5C => "subss",
                0x59 => "mulss",
                else => return error.UnknownInstruction,
            };
            return w.print("{s} {s}, {s}", .{ name, xmm(reg_field), xmm(rm.reg) });
        },
        else => {},
    }
    if (second == 0x2E and !r.wide()) return w.print("ucomiss {s}, {s}", .{ xmm(reg_field), xmm(rm.reg) });
    if (!r.wide()) return error.UnknownInstruction;
    if (second == 0xAF) return w.print("imul {s}, {s}", .{ reg64(reg_field), reg64(rm.reg) });
    if (second & 0xF0 == 0x40) return w.print("cmov{s} {s}, {s}", .{ condName(second), reg64(reg_field), reg64(rm.reg) });
    return error.UnknownInstruction;
}
