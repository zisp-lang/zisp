const std = @import("std");
const testing = std.testing;
const zisp = @import("zisp");
const value = zisp.value;
const heap_mod = zisp.heap;
const symbol_mod = zisp.symbol;
const Evaluator = zisp.eval.Evaluator;
const Value = value.Value;

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    interner: symbol_mod.Interner,
    heap: zisp.Heap,
    ev: Evaluator,

    fn init(allocator: std.mem.Allocator) !*Fixture {
        const fx = try allocator.create(Fixture);
        fx.* = .{
            .arena = std.heap.ArenaAllocator.init(allocator),
            .interner = try symbol_mod.Interner.init(allocator),
            .heap = undefined,
            .ev = undefined,
        };
        try symbol_mod.initStandardSymbols(&fx.interner);
        fx.heap = zisp.Heap.init(fx.arena.allocator());
        fx.ev = Evaluator.init(allocator, &fx.heap, &fx.interner);
        fx.ev.io = std.testing.io;
        try zisp.eval.registerStandardSpecialForms(&fx.ev);
        try zisp.builtins.registerStandard(&fx.ev);
        try zisp.builtins.registerSystem(&fx.ev);
        return fx;
    }

    fn deinit(self: *Fixture, allocator: std.mem.Allocator) void {
        self.ev.deinit();
        self.interner.deinit();
        self.arena.deinit();
        allocator.destroy(self);
    }
};

/// For each `(native-corpus-define 'name '(lambda ...))` in the native
/// corpus, the length of the machine code `arch` gets for the lambda,
/// 0 when it gets none, keyed by the name.
fn corpusMachineCode(fx: *Fixture, arch: std.Target.Cpu.Arch, made: *std.StringHashMapUnmanaged(usize)) !void {
    const define = try fx.interner.intern("NATIVE-CORPUS-DEFINE");
    const not_symbol = try fx.interner.intern("NOT");
    var tk = zisp.reader.Source.init(@embedFile("../lisp/native-corpus.lisp"));
    var rd = zisp.reader.Reader.init(&tk, &fx.heap, &fx.interner);
    zisp.builtins.readtables.install(&fx.ev, &rd);
    while (try rd.read()) |read| {
        const form = if (heap_mod.car(read).equalsRaw(not_symbol)) heap_mod.car(heap_mod.cdr(read)) else read;
        if (!form.isCons() or !heap_mod.car(form).equalsRaw(define)) continue;
        const name = heap_mod.car(heap_mod.cdr(heap_mod.car(heap_mod.cdr(form))));
        const lambda = heap_mod.car(heap_mod.cdr(heap_mod.car(heap_mod.cdr(heap_mod.cdr(form)))));
        const params = heap_mod.car(heap_mod.cdr(lambda));
        const body = heap_mod.cdr(heap_mod.cdr(lambda));
        const code = try zisp.compiler.machineCode(&fx.ev, arch, params, body, testing.allocator);
        defer if (code) |bytes| testing.allocator.free(bytes);
        try made.put(testing.allocator, symbol_mod.symbol(name).name, if (code) |bytes| bytes.len else 0);
    }
}

fn expectMachineCodeFor(arch: std.Target.Cpu.Arch) !void {
    const fx = try Fixture.init(testing.allocator);
    defer fx.deinit(testing.allocator);
    var made: std.StringHashMapUnmanaged(usize) = .empty;
    defer made.deinit(testing.allocator);
    try corpusMachineCode(fx, arch, &made);
    try testing.expectEqual(@as(u32, 51), made.count());
    try testing.expect(made.get("NATIVE-BOUNDED-ARITHMETIC").? < made.get("NATIVE-FIXNUM-ARITHMETIC").?);
    var it = made.iterator();
    while (it.next()) |entry| {
        const expected = !std.mem.eql(u8, entry.key_ptr.*, "NATIVE-CORPUS-BYTECODE");
        testing.expectEqual(expected, entry.value_ptr.* > 0) catch |err| {
            std.debug.print("{s}\n", .{entry.key_ptr.*});
            return err;
        };
    }
}

test "the native backend makes aarch64 code for each function the native corpus defines but the one it leaves as bytecode" {
    try expectMachineCodeFor(.aarch64);
}

test "the native backend makes x86_64 code for each function the native corpus defines but the one it leaves as bytecode" {
    try expectMachineCodeFor(.x86_64);
}

test "the native backend makes no code for a target it has no assembler for" {
    const fx = try Fixture.init(testing.allocator);
    defer fx.deinit(testing.allocator);
    var made: std.StringHashMapUnmanaged(usize) = .empty;
    defer made.deinit(testing.allocator);
    try corpusMachineCode(fx, .riscv64, &made);
    try testing.expectEqual(@as(usize, 0), made.get("NATIVE-TAK").?);
}

const native = zisp.compiler.native;
const Reloc = native.Reloc;

test "relocating machine code puts a symbol, its function cell and a constant slot's address in the words named" {
    const fx = try Fixture.init(testing.allocator);
    defer fx.deinit(testing.allocator);
    const sym = try fx.interner.intern("RELOCATED");
    const constants = [_]Value{ value.NIL, value.T };
    var bytes: [24]u8 = @splat(0);
    const relocs = [_]Reloc{
        .{ .at = 0, .kind = .symbol, .operand = sym.raw },
        .{ .at = 8, .kind = .cell, .operand = sym.raw },
        .{ .at = 16, .kind = .constant, .operand = 1 },
    };

    try native.relocate(&bytes, &relocs, &constants);

    try testing.expectEqual(sym.raw, std.mem.readInt(u64, bytes[0..8], .little));
    try testing.expectEqual(@as(u64, @intFromPtr(&symbol_mod.symbol(sym).function_cell)), std.mem.readInt(u64, bytes[8..16], .little));
    try testing.expectEqual(@as(u64, @intFromPtr(&constants[1])), std.mem.readInt(u64, bytes[16..24], .little));
}

test "relocating machine code refuses a word past its end, a constant it lacks, a cell of no symbol and a kind it does not know" {
    const constants = [_]Value{value.NIL};
    var bytes: [8]u8 = @splat(0);
    const broken = [_]Reloc{
        .{ .at = 4, .kind = .constant, .operand = 0 },
        .{ .at = 0, .kind = .constant, .operand = 1 },
        .{ .at = 0, .kind = .cell, .operand = value.Value.fromFixnum(3).raw },
        .{ .at = 0, .kind = @fromBackingInt(9), .operand = 0 },
    };
    for (broken) |reloc| try testing.expectError(error.InvalidReloc, native.relocate(&bytes, &.{reloc}, &constants));
}

test "machine code saved under another key, or with a relocation it cannot make, is not loaded" {
    const constants = [_]Value{value.NIL};
    const bytes: [8]u8 = @splat(0);
    try testing.expectEqual(@as(?usize, null), try native.loadSaved(testing.allocator, native.saved_key ^ 2, &bytes, &.{}, &constants));
    const broken = [_]Reloc{.{ .at = 0, .kind = .constant, .operand = 1 }};
    try testing.expectEqual(@as(?usize, null), try native.loadSaved(testing.allocator, native.saved_key, &bytes, &broken, &constants));
}
