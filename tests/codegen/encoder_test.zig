const std = @import("std");
const testing = std.testing;
const zisp = @import("zisp");
const A = zisp.compiler.aarch64;
const X = zisp.compiler.x86_64;

/// The instruction lines of an assembly source: those that are not
/// blank and are not directives.
fn instructionLines(allocator: std.mem.Allocator, source: []const u8) ![]const []const u8 {
    var lines: std.ArrayListUnmanaged([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, source, '\n');
    while (it.next()) |line| {
        if (line.len == 0 or line[0] == '.') continue;
        try lines.append(allocator, line);
    }
    return lines.items;
}

/// Compare encoded instructions, which end at the offsets in `ends`,
/// with the assembled bytes, naming the source line of the first that
/// differs.
fn expectSameInstructions(source: []const u8, assembled: []const u8, encoded: []const u8, ends: []const usize) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const lines = try instructionLines(arena.allocator(), source);
    try testing.expectEqual(lines.len, ends.len);
    var start: usize = 0;
    for (ends, lines) |end, line| {
        if (end > assembled.len or !std.mem.eql(u8, assembled[start..end], encoded[start..end])) {
            std.debug.print("{s}: assembled {x}, encoded {x}\n", .{ line, assembled[start..@min(end, assembled.len)], encoded[start..end] });
            return error.TestExpectedEqual;
        }
        start = end;
    }
    try testing.expectEqual(assembled.len, encoded.len);
}

test "the aarch64 encoders make the bytes the assembler makes for each instruction in the source" {
    const words = [_]u32{
        A.movz(.x0, 0x150, 0),
        A.movz(.x9, 0xffff, 1),
        A.movz(.x28, 1, 3),
        A.movn(.x1, 55, 0),
        A.movk(.x2, 0x1234, 2),
        A.mov(.x19, .x0),
        A.mov(.x0, .x30),
        A.addImm(.x9, .x9, 2),
        A.addImm(.x29, A.Reg.sp, 0),
        A.addImm(A.Reg.sp, A.Reg.sp, 4095),
        A.addsImm(.x3, .x4, 8),
        A.subImm(A.Reg.sp, A.Reg.sp, 64),
        A.subsImm(.x5, .x6, 1),
        A.cmpImm(.x22, 10),
        A.add(.x0, .x1, .x2),
        A.adds(.x9, .x21, .x22),
        A.sub(.x7, .x8, .x9),
        A.subs(.x10, .x11, .x12),
        A.cmp(.x22, .x23),
        A.@"and"(.x0, .x1, .x2),
        A.orr(.x3, .x4, .x5),
        A.eor(.x6, .x7, .x8),
        A.tst(.x9, .x10),
        A.andImm(.x0, .x1, 0x7).?,
        A.andImm(.x2, .x3, 0xfffffffffffffff8).?,
        A.orrImm(.x4, .x5, 0x5555555555555555).?,
        A.eorImm(.x6, .x7, 0xff00ff00ff00ff00).?,
        A.tstImm(.x8, 0x7).?,
        A.tstImm(.x0, 0x8000000000000000).?,
        A.lslImm(.x9, .x9, 3),
        A.lslImm(.x0, .x1, 1),
        A.lsrImm(.x2, .x3, 32),
        A.asrImm(.x4, .x5, 3),
        A.mul(.x6, .x7, .x8),
        A.smulh(.x9, .x10, .x11),
        A.csel(.x0, .x1, .x2, .eq),
        A.csel(.x3, .x4, .x5, .lt),
        A.cset(.x6, .ne),
        A.cset(.x7, .vs),
        A.ldr(.x9, .x19, 8),
        A.ldr(.x23, .x20, 0),
        A.ldr(.x0, A.Reg.sp, 32760),
        A.str(.x9, .x20, 16),
        A.str(.x21, A.Reg.sp, 0),
        A.ldur(.x0, .x16, -3),
        A.ldur(.x9, .x17, 253),
        A.stur(.x16, .x20, -8),
        A.stur(.x9, .x17, 255),
        A.ldurb(.x0, .x16, -3),
        A.ldurb(.x2, .x3, 255),
        A.ldrLiteral(.x16, 16),
        A.ldrLiteral(.x1, -1048576),
        A.stp(.pre, .x29, .x30, A.Reg.sp, -64),
        A.stp(.offset, .x19, .x20, A.Reg.sp, 16),
        A.stp(.offset, .x21, .x22, .x20, 40),
        A.ldp(.post, .x29, .x30, A.Reg.sp, 64),
        A.ldp(.offset, .x21, .x22, A.Reg.sp, 32),
        A.ldp(.pre, .x0, .x1, .x2, -512),
        A.stp(.post, .x3, .x4, .x5, 504),
        A.b(16),
        A.b(-24),
        A.bl(4096),
        A.bl(-134217728),
        A.bCond(.ge, 40),
        A.bCond(.vs, -12),
        A.bCond(.eq, 1048572),
        A.cbnz(.x1, 8),
        A.cbz(.x0, -1048576),
        A.cbnz(.x22, 64),
        A.ret(),
        A.blr(.x16),
        A.br(.x17),
        A.brk(0),
        A.brk(1000),
        A.fadd(.s0, .s1, .s2),
        A.fsub(.s3, .s4, .s5),
        A.fmul(.s6, .s7, .s31),
        A.fcmp(.s0, .s1),
        A.fmovToFloat(.s0, .x1),
        A.fmovFromFloat(.x2, .s3),
    };
    var encoded: [words.len * 4]u8 = undefined;
    var ends: [words.len]usize = undefined;
    for (words, 0..) |word, i| {
        std.mem.writeInt(u32, encoded[i * 4 ..][0..4], word, .little);
        ends[i] = (i + 1) * 4;
    }
    try expectSameInstructions(@embedFile("aarch64.s"), @embedFile("assembled-aarch64"), &encoded, &ends);
}

test "a value that is no rotated run of ones has no aarch64 logical immediate" {
    try testing.expectEqual(@as(?u13, null), A.bitmask(0));
    try testing.expectEqual(@as(?u13, null), A.bitmask(~@as(u64, 0)));
    try testing.expectEqual(@as(?u13, null), A.bitmask(0b101));
}

const Recorder = struct {
    code: X.Code,
    ends: std.ArrayListUnmanaged(usize) = .empty,

    fn add(self: *Recorder, result: anyerror!void) !void {
        try result;
        try self.ends.append(testing.allocator, self.code.bytes.items.len);
    }
};

test "the x86_64 encoders make the bytes the assembler makes for each instruction in the source" {
    var r: Recorder = .{ .code = .{ .allocator = testing.allocator } };
    defer r.code.deinit();
    defer r.ends.deinit(testing.allocator);
    const c = &r.code;
    try r.add(c.push(.rbx));
    try r.add(c.push(.r12));
    try r.add(c.pop(.r15));
    try r.add(c.pop(.rbp));
    try r.add(c.mov(.rbx, .rdi));
    try r.add(c.mov(.r12, .rsi));
    try r.add(c.mov(.rax, .r13));
    try r.add(c.mov(.r9, .r8));
    try r.add(c.load(.r15, .{ .base = .r12 }));
    try r.add(c.load(.rax, .{ .base = .rbx, .disp = 16 }));
    try r.add(c.load(.rcx, .{ .base = .rsp, .disp = 8 }));
    try r.add(c.load(.rdx, .{ .base = .rbp }));
    try r.add(c.load(.r8, .{ .base = .r13 }));
    try r.add(c.load(.rsi, .{ .base = .rdi, .disp = 4096 }));
    try r.add(c.load(.rdi, .{ .base = .r12, .disp = -8 }));
    try r.add(c.store(.{ .base = .r12, .disp = 40 }, .r13));
    try r.add(c.store(.{ .base = .rsp }, .rax));
    try r.add(c.store(.{ .base = .rbp, .disp = -200 }, .r14));
    try r.add(c.movImm(.rax, 5));
    try r.add(c.movImm(.r10, -56));
    try r.add(c.movImm(.r11, 2147483647));
    try r.add(c.movImm64(.rax, 0x123456789abcdef0));
    try r.add(c.movImm64(.r14, 0x0123456789abcdef));
    try r.add(c.movImm32(.rax, 336));
    try r.add(c.movImm32(.r9, 4000000000));
    try r.add(c.storeImm(.{ .base = .r12, .disp = 48 }, 0));
    try r.add(c.storeImm(.{ .base = .rsp, .disp = 16 }, -1));
    try r.add(c.lea(.rdx, .{ .base = .r12, .disp = 40 }));
    try r.add(c.lea(.rax, .{ .base = .rsp, .disp = 1024 }));
    try r.add(c.alu(.add, .rax, .r14));
    try r.add(c.alu(.sub, .rbx, .r15));
    try r.add(c.alu(.@"and", .rcx, .rdx));
    try r.add(c.alu(.@"or", .rsi, .rdi));
    try r.add(c.alu(.xor, .r8, .r9));
    try r.add(c.alu(.cmp, .r14, .r15));
    try r.add(c.aluLoad(.add, .rax, .{ .base = .rbx, .disp = 8 }));
    try r.add(c.aluLoad(.cmp, .r10, .{ .base = .rsp, .disp = 24 }));
    try r.add(c.aluImm(.add, .rax, 8));
    try r.add(c.aluImm(.add, .rax, 1000));
    try r.add(c.aluImm(.sub, .r9, 16));
    try r.add(c.aluImm(.cmp, .rcx, 300));
    try r.add(c.aluImm(.@"and", .rdx, -8));
    try r.add(c.aluImm(.@"or", .r11, 1));
    try r.add(c.aluImm(.xor, .rax, 127));
    try r.add(c.aluImm(.cmp, .rax, -129));
    try r.add(c.aluStoreImm(.add, .{ .base = .rbx, .disp = 8 }, 2));
    try r.add(c.aluStoreImm(.sub, .{ .base = .rsp }, 1000));
    try r.add(c.aluStoreImm(.cmp, .{ .base = .r13, .disp = 16 }, 0));
    try r.add(c.xor32(.r13, .r13));
    try r.add(c.xor32(.rax, .rax));
    try r.add(c.xor32(.r8, .r9));
    try r.add(c.@"test"(.rdx, .rdx));
    try r.add(c.@"test"(.r14, .rax));
    try r.add(c.testImm(.rax, 7));
    try r.add(c.testImm(.rcx, 7));
    try r.add(c.testImm(.r12, 1024));
    try r.add(c.shiftImm(.shl, .rax, 3));
    try r.add(c.shiftImm(.shl, .r9, 1));
    try r.add(c.shiftImm(.shr, .rdx, 32));
    try r.add(c.shiftImm(.sar, .r11, 3));
    try r.add(c.imul(.rax, .r14));
    try r.add(c.imul(.r9, .rcx));
    try r.add(c.cmov(.l, .rax, .rdx));
    try r.add(c.cmov(.e, .r10, .r11));
    try r.add(c.jmp(0x1000));
    try r.add(c.jmp(-0x1000));
    try r.add(c.jcc(.ge, 0x1000));
    try r.add(c.jcc(.o, -200));
    try r.add(c.call(0x10000));
    try r.add(c.callReg(.rax));
    try r.add(c.callReg(.r11));
    try r.add(c.jmpReg(.r10));
    try r.add(c.ret());
    try r.add(c.movdToXmm(.xmm0, .rax));
    try r.add(c.movdToXmm(.xmm9, .r10));
    try r.add(c.movdFromXmm(.rax, .xmm1));
    try r.add(c.movdFromXmm(.r11, .xmm12));
    try r.add(c.addss(.xmm0, .xmm1));
    try r.add(c.subss(.xmm8, .xmm2));
    try r.add(c.mulss(.xmm3, .xmm15));
    try r.add(c.ucomiss(.xmm0, .xmm1));
    try r.add(c.ucomiss(.xmm10, .xmm2));
    try expectSameInstructions(@embedFile("x86_64.s"), @embedFile("assembled-x86_64"), c.bytes.items, r.ends.items);
}
