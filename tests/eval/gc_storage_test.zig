//! Collections that the storage of large arrays makes due, and the ones
//! `gc` runs inside a form.

const std = @import("std");
const testing = std.testing;
const zisp = @import("zisp");
const symbol_mod = zisp.symbol;
const Evaluator = zisp.eval.Evaluator;

const corpus_path = "tests/lisp/gc-storage.lisp";
const trigger_bytes = 1 << 20;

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
        allocator.destroy(self);
    }
};

test "a form that makes and drops large arrays holds no more than the trigger allows" {
    const fx = try Fixture.init(testing.allocator);
    defer fx.deinit(testing.allocator);

    try zisp.builtins.system.loadPath(&fx.ev, corpus_path);
    fx.ev.gc_requested = true;
    try zisp.eval.collect.collect(&fx.ev);
    fx.heap.storage_trigger = trigger_bytes;
    const majors_before = fx.ev.major_count;
    const held_before = fx.heap.storage_live;

    // The loop hands out 8 MB of array storage in one form, where no
    // collection at a top level form can run.
    try zisp.builtins.system.loadPath(&fx.ev, corpus_path);

    try testing.expect(fx.heap.storage_live -| held_before < 2 * trigger_bytes);
    try testing.expect(fx.ev.major_count > majors_before);
}

test "each gc call inside one form runs a major collection where it is called" {
    const fx = try Fixture.init(testing.allocator);
    defer fx.deinit(testing.allocator);
    const majors_before = fx.ev.major_count;

    try zisp.builtins.system.loadPath(&fx.ev, "tests/lisp/gc-within-form.lisp");

    try testing.expect(fx.ev.major_count - majors_before >= 3);
}
