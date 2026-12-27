const std = @import("std");
const testing = std.testing;
const zisp = @import("zisp");
const DA = zisp.compiler.decode_aarch64;
const DX = zisp.compiler.decode_x86_64;

/// An instruction line of an assembly source as the decoder writes it:
/// a branch to `labelN+offset` from `labelN:` reads `.+offset`.
fn expectedText(allocator: std.mem.Allocator, line: []const u8) ![]const u8 {
    const colon = std.mem.indexOf(u8, line, ": ") orelse return line;
    const label = line[0..colon];
    const rest = line[colon + 2 ..];
    return std.mem.replaceOwned(u8, allocator, rest, label, ".");
}

fn instructionLines(allocator: std.mem.Allocator, source: []const u8) ![]const []const u8 {
    var lines: std.ArrayListUnmanaged([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, source, '\n');
    while (it.next()) |line| {
        if (line.len == 0 or line[0] == '.') continue;
        try lines.append(allocator, try expectedText(allocator, line));
    }
    return lines.items;
}

test "the aarch64 decoder writes each instruction the assembler made as the source wrote it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const lines = try instructionLines(arena.allocator(), @embedFile("aarch64.s"));
    const bytes = @embedFile("assembled-aarch64");
    try testing.expectEqual(lines.len * 4, bytes.len);
    for (lines, 0..) |line, i| {
        var out: std.Io.Writer.Allocating = .init(arena.allocator());
        try DA.write(&out.writer, std.mem.readInt(u32, bytes[i * 4 ..][0..4], .little));
        try testing.expectEqualStrings(line, out.written());
    }
}

test "the x86_64 decoder writes each instruction the assembler made as the source wrote it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const lines = try instructionLines(arena.allocator(), @embedFile("x86_64.s"));
    const bytes: []const u8 = @embedFile("assembled-x86_64");
    var at: usize = 0;
    for (lines) |line| {
        var out: std.Io.Writer.Allocating = .init(arena.allocator());
        at += try DX.write(&out.writer, bytes[at..]);
        try testing.expectEqualStrings(line, out.written());
    }
    try testing.expectEqual(bytes.len, at);
}

fn aarch64Text(word: u32) ![]const u8 {
    const buffer = struct {
        var bytes: [80]u8 = undefined;
    };
    var w: std.Io.Writer = .fixed(&buffer.bytes);
    try DA.write(&w, word);
    return w.buffered();
}

test "an aarch64 word in no form the encoders make is written as a word" {
    try testing.expectEqualStrings(".word 0x00000000", try aarch64Text(0));
}

test "an aarch64 logical immediate with reserved fields is written as a word" {
    try testing.expectEqualStrings(".word 0x9240fc00", try aarch64Text(0x9240FC00));
}

test "the aarch64 forms near the ones the encoders make are written as words" {
    const near = [_]u32{
        0xD3401C00, // ubfm that is neither lsl nor lsr
        0x9A820420, // csinc with registers
        0xD65F0020, // ret through x1
    };
    for (near) |word| try testing.expectEqualStrings(".word", (try aarch64Text(word))[0..5]);
}

fn x86Text(instruction: []const u8) ![]const u8 {
    const buffer = struct {
        var bytes: [80]u8 = undefined;
    };
    var w: std.Io.Writer = .fixed(&buffer.bytes);
    _ = try DX.write(&w, instruction);
    return w.buffered();
}

test "x86_64 bytes in no form the encoders make are written one byte at a time" {
    const unknown = [_][]const u8{
        &.{0x90}, // nop
        &.{ 0x66, 0x90 }, // a prefix on a one-byte opcode
        &.{ 0x48, 0xB8, 1, 2 }, // movabs cut short
        &.{ 0x48, 0x8B, 0x05, 0, 0, 0, 0 }, // rip-relative
        &.{ 0x48, 0x8B, 0x04, 0x88 }, // an index register
        &.{ 0x48, 0x8B, 0xC0 }, // mov reg, reg through 0x8b
        &.{ 0xFF, 0xC0 }, // inc
        &.{ 0x48, 0x31, 0x00 }, // xor to memory
        &.{ 0x31, 0x00 }, // xor32 to memory
        &.{ 0x48, 0x03, 0xC0 }, // add reg, reg through 0x03
        &.{ 0x48, 0x81, 0xD0, 0, 0, 0, 0 }, // adc
        &.{ 0x48, 0xC7, 0xC8, 0, 0, 0, 0 }, // c7 with a digit other than 0
        &.{ 0x48, 0xF7, 0x00, 0, 0, 0, 0 }, // test of memory
        &.{ 0x48, 0xC1, 0xC0, 1 }, // rol
        &.{ 0x48, 0xC1, 0x00, 1 }, // shift of memory
        &.{ 0x48, 0x85, 0x00 }, // test with memory
        &.{0x48}, // a REX prefix alone
        &.{ 0x48, 0x90 }, // nop with REX.W
        &.{ 0x66, 0x0F, 0x6F, 0xC0 }, // movdqa
        &.{ 0x66, 0x48, 0x0F, 0x6E, 0xC0 }, // movq
        &.{ 0xF3, 0x0F, 0x51, 0xC0 }, // sqrtss
        &.{ 0xF3, 0x48, 0x0F, 0x58, 0xC0 }, // addss with REX.W
        &.{ 0x0F, 0x2E, 0x00 }, // ucomiss from memory
        &.{ 0x0F, 0xAF, 0xC0 }, // imul without REX.W
        &.{ 0x48, 0x0F, 0x0B, 0xC0 }, // ud2
        &.{ 0x0F, 0x84, 0 }, // jcc cut short
        &.{ 0xE9, 0 }, // jmp cut short
        &.{0x0F}, // an escape alone
    };
    for (unknown) |bytes| {
        const expected = try std.fmt.allocPrint(testing.allocator, ".byte 0x{x:0>2}", .{bytes[0]});
        defer testing.allocator.free(expected);
        try testing.expectEqualStrings(expected, try x86Text(bytes));
    }
}
