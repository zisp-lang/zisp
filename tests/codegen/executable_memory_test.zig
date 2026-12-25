const std = @import("std");
const builtin = @import("builtin");
const testing = std.testing;
const zisp = @import("zisp");
const executable_memory = zisp.compiler.executable_memory;
const Value = zisp.value.Value;

const ReturnsWord = *const fn () callconv(.c) u64;

/// Machine code for a function of no arguments that returns `word`,
/// which fits in 16 bits on aarch64 and in a signed 32 bits on x86_64.
fn returnWord(word: u64, out: []u8) []const u8 {
    switch (builtin.cpu.arch) {
        .aarch64 => {
            const movz_x0: u32 = 0xD2800000;
            const movn_x0: u32 = 0x92800000;
            const ret: u32 = 0xD65F03C0;
            const move = if (word <= 0xFFFF) movz_x0 | @as(u32, @intCast(word)) << 5 else movn_x0 | @as(u32, @intCast(~word)) << 5;
            std.mem.writeInt(u32, out[0..4], move, .little);
            std.mem.writeInt(u32, out[4..8], ret, .little);
            return out[0..8];
        },
        .x86_64 => {
            const signed: i64 = @bitCast(word);
            out[0..3].* = .{ 0x48, 0xC7, 0xC0 }; // mov rax, imm32
            std.mem.writeInt(i32, out[3..7], @intCast(signed), .little);
            out[7] = 0xC3; // ret
            return out[0..8];
        },
        else => unreachable,
    }
}

fn callReturning(n: i64) !i64 {
    var buffer: [8]u8 = undefined;
    const region = try executable_memory.load(returnWord(Value.fromFixnum(n).raw, &buffer));
    defer region.unmap();
    const function: ReturnsWord = @ptrCast(region.bytes.ptr);
    return (Value{ .raw = function() }).toFixnum();
}

test "machine code loaded into executable memory returns the fixnum it was made for" {
    if (!executable_memory.supported) return error.SkipZigTest;
    try testing.expectEqual(@as(i64, 42), try callReturning(42));
}

test "machine code loaded into executable memory returns a negative fixnum" {
    if (!executable_memory.supported) return error.SkipZigTest;
    try testing.expectEqual(@as(i64, -7), try callReturning(-7));
}
