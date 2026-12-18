//! Integer operations give back the space their intermediate values took.

const std = @import("std");
const testing = std.testing;
const zisp = @import("zisp");
const symbol_mod = zisp.symbol;
const Evaluator = zisp.eval.Evaluator;

const corpus_path = "tests/lisp/integer-scratch.lisp";
/// Far less than the loop's 100,000 operations would take in scratch
/// space if each one kept its intermediate values there.
const allowed_growth = 64 << 10;

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    storage: std.heap.ArenaAllocator,
    interner: symbol_mod.Interner,
    heap: zisp.Heap,
    ev: Evaluator,

    fn init(allocator: std.mem.Allocator) !*Fixture {
        const fx = try allocator.create(Fixture);
        fx.* = .{
            .arena = std.heap.ArenaAllocator.init(allocator),
            .storage = std.heap.ArenaAllocator.init(allocator),
            .interner = try symbol_mod.Interner.init(allocator),
            .heap = undefined,
            .ev = undefined,
        };
        try symbol_mod.initStandardSymbols(&fx.interner);
        fx.heap = zisp.Heap.initSplit(fx.arena.allocator(), fx.storage.allocator());
        fx.ev = Evaluator.init(allocator, &fx.heap, &fx.interner);
        fx.ev.io = testing.io;
        try zisp.eval.registerStandardSpecialForms(&fx.ev);
        try zisp.builtins.registerStandard(&fx.ev);
        try zisp.builtins.registerSystem(&fx.ev);
        return fx;
    }

    fn deinit(self: *Fixture, allocator: std.mem.Allocator) void {
        self.ev.deinit();
        self.interner.deinit();
        self.arena.deinit();
        self.storage.deinit();
        allocator.destroy(self);
    }
};

test "a loop of bitwise operations and shifts does not grow the heap's scratch space" {
    const fx = try Fixture.init(testing.allocator);
    defer fx.deinit(testing.allocator);
    // The object regions come from scratch space too, and a build that
    // holds reclaimed blocks back rather than handing them out again
    // grows them on every collection.
    fx.heap.torture = 0;
    fx.heap.objects.quarantine = false;

    try zisp.builtins.system.loadPath(&fx.ev, corpus_path);
    try zisp.eval.collect.collect(&fx.ev);
    const capacity_before = fx.arena.queryCapacity();

    try zisp.builtins.system.loadPath(&fx.ev, corpus_path);
    try zisp.eval.collect.collect(&fx.ev);

    try testing.expect(fx.arena.queryCapacity() - capacity_before < allowed_growth);
}
