const std = @import("std");
const zisp = @import("zisp");
const value = zisp.value;
const heap = zisp.heap;
const Value = value.Value;

test "Cons is 16 bytes" {
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(heap.Cons));
}

test "HeapHeader is 8 bytes" {
    try std.testing.expectEqual(@as(usize, 8), @sizeOf(heap.HeapHeader));
}

test "alloc cons round-trip" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = heap.Heap.init(arena.allocator());

    const v = try h.allocCons(Value.fromFixnum(1), Value.fromFixnum(2));
    try std.testing.expect(v.isCons());
    try std.testing.expectEqual(@as(i64, 1), heap.car(v).toFixnum());
    try std.testing.expectEqual(@as(i64, 2), heap.cdr(v).toFixnum());
}

test "setCar / setCdr modify in place" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = heap.Heap.init(arena.allocator());

    const v = try h.allocCons(Value.fromFixnum(1), Value.fromFixnum(2));
    heap.setCar(&h, v, Value.fromFixnum(10));
    heap.setCdr(&h, v, Value.fromFixnum(20));
    try std.testing.expectEqual(@as(i64, 10), heap.car(v).toFixnum());
    try std.testing.expectEqual(@as(i64, 20), heap.cdr(v).toFixnum());
}

test "1M-cell list allocation and traversal" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = heap.Heap.init(arena.allocator());

    var head = value.SPECIAL_UNBOUND;
    var i: i64 = 1_000_000;
    while (i >= 1) : (i -= 1) {
        head = try h.allocCons(Value.fromFixnum(i), head);
    }

    var cur = head;
    var expected: i64 = 1;
    while (cur.isCons()) {
        try std.testing.expectEqual(expected, heap.car(cur).toFixnum());
        cur = heap.cdr(cur);
        expected += 1;
    }
    try std.testing.expectEqual(@as(i64, 1_000_001), expected);
}

test "nested cons (a (b c) d)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = heap.Heap.init(arena.allocator());

    const inner = try h.allocCons(
        Value.fromChar('b'),
        try h.allocCons(Value.fromChar('c'), value.SPECIAL_UNBOUND),
    );
    const outer = try h.allocCons(
        Value.fromChar('a'),
        try h.allocCons(
            inner,
            try h.allocCons(Value.fromChar('d'), value.SPECIAL_UNBOUND),
        ),
    );

    try std.testing.expectEqual(@as(u21, 'a'), heap.car(outer).toChar());
    const second = heap.car(heap.cdr(outer));
    try std.testing.expect(second.isCons());
    try std.testing.expectEqual(@as(u21, 'b'), heap.car(second).toChar());
    try std.testing.expectEqual(@as(u21, 'c'), heap.car(heap.cdr(second)).toChar());
    try std.testing.expectEqual(@as(u21, 'd'), heap.car(heap.cdr(heap.cdr(outer))).toChar());
}

test "setSlot writes an array element" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = heap.Heap.init(arena.allocator());

    const v = try h.allocArray(&.{2}, .t);
    heap.setSlot(&h, v, 1, Value.fromFixnum(7));
    try std.testing.expectEqual(@as(i64, 7), heap.arrayElements(v)[1].toFixnum());
}

test "setSlot writes a structure slot" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = heap.Heap.init(arena.allocator());

    const name = Value.fromFixnum(0);
    const v = try h.allocStructure(name, &.{ Value.fromFixnum(1), Value.fromFixnum(2) });
    heap.setSlot(&h, v, 0, Value.fromFixnum(9));
    try std.testing.expectEqual(@as(i64, 9), heap.asStructure(v).slice()[0].toFixnum());
    try std.testing.expectEqual(@as(i64, 2), heap.asStructure(v).slice()[1].toFixnum());
}

test "storing into a tenured cons marks the card it sits on" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = heap.Heap.init(arena.allocator());

    // Take the cell out of the tenured space directly: what the barrier
    // records is a store into something a collection would otherwise
    // pass over.
    const bytes = try h.objects.allocTenuredCons();
    const cell = Value.fromConsAddr(@intFromPtr(bytes.ptr));
    heap.setCar(&h, cell, value.NIL);
    heap.setCdr(&h, cell, value.NIL);
    try std.testing.expect(!h.objects.cardMarked(@intFromPtr(bytes.ptr)));

    const young = try h.allocCons(value.NIL, value.NIL);
    heap.setCar(&h, cell, young);
    try std.testing.expect(h.objects.cardMarked(@intFromPtr(bytes.ptr)));
}

test "a metered heap counts the storage it hands out and takes back" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var buffer: [8192]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&buffer);
    var h = heap.Heap.initSplit(arena.allocator(), fixed.allocator());
    h.meterStorage();
    h.meterStorage();

    const block = try h.storage.alloc(u8, 1000);
    try std.testing.expectEqual(@as(usize, 1000), h.storage_live);
    try std.testing.expect(h.storage.resize(block, 4000));
    try std.testing.expectEqual(@as(usize, 4000), h.storage_live);
    try std.testing.expect(h.storage.resize(block.ptr[0..4000], 500));
    try std.testing.expectEqual(@as(usize, 500), h.storage_live);
    const moved = h.storage.remap(block.ptr[0..500], 2000).?;
    try std.testing.expectEqual(@as(usize, 2000), h.storage_live);
    h.storage.free(moved);
    try std.testing.expectEqual(@as(usize, 0), h.storage_live);
}

test "a metered heap counts nothing for storage its backing refuses" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var failing = std.testing.FailingAllocator.init(arena.allocator(), .{
        .fail_index = 1,
        .resize_fail_index = 0,
    });
    var h = heap.Heap.initSplit(arena.allocator(), failing.allocator());
    h.meterStorage();

    const block = try h.storage.alloc(u8, 100);
    try std.testing.expectError(error.OutOfMemory, h.storage.alloc(u8, 100));
    try std.testing.expect(!h.storage.resize(block, 200));
    try std.testing.expect(h.storage.remap(block, 200) == null);
    try std.testing.expectEqual(@as(usize, 100), h.storage_live);
}

test "storage grown past the trigger and half of what is held makes a collection due" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = heap.Heap.init(arena.allocator());
    h.meterStorage();
    h.storage_trigger = 1000;

    _ = try h.storage.alloc(u8, 999);
    try std.testing.expect(!h.storageDue());
    _ = try h.storage.alloc(u8, 1);
    try std.testing.expect(h.storageDue());
}

test "storage handed out and given back before a collection makes none due" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = heap.Heap.init(arena.allocator());
    h.meterStorage();
    h.storage_trigger = 1000;

    for (0..10) |_| {
        const block = try h.storage.alloc(u8, 500);
        h.storage.free(block);
    }
    try std.testing.expect(!h.storageDue());
}

test "storage growth smaller than half of what is held makes no collection due" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var h = heap.Heap.init(arena.allocator());
    h.meterStorage();
    h.storage_trigger = 1000;
    h.storage_after_collection = 10_000;
    h.storage_live = 10_000;

    _ = try h.storage.alloc(u8, 2000);
    try std.testing.expect(!h.storageDue());
}
