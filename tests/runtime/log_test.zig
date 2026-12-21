const std = @import("std");
const builtin = @import("builtin");
const testing = std.testing;
const zisp = @import("zisp");
const log = zisp.log;
const value = zisp.value;
const symbol_mod = zisp.symbol;
const Evaluator = zisp.eval.Evaluator;

const logging_compiled_in = builtin.mode == .debug or builtin.mode == .safe;

fn turnEverythingOff() void {
    for (std.enums.values(log.Category)) |category| log.setEnabled(category, false);
}

const Recorder = struct {
    lines: std.ArrayListUnmanaged(u8) = .empty,
    calls: usize = 0,

    fn write(context: *anyopaque, line: []const u8) void {
        const self: *Recorder = @ptrCast(@alignCast(context));
        self.calls += 1;
        self.lines.appendSlice(testing.allocator, line) catch unreachable;
    }

    fn install(self: *Recorder) void {
        log.sink = .{ .context = self, .write = &write };
    }

    fn deinit(self: *Recorder) void {
        log.sink = null;
        self.lines.deinit(testing.allocator);
    }
};

test "a category set on is enabled in Debug and ReleaseSafe and off in ReleaseFast" {
    defer turnEverythingOff();
    log.setEnabled(.gc, true);
    log.setEnabled(.reader, false);

    try testing.expectEqual(logging_compiled_in, log.isEnabled(.gc));
    try testing.expect(!log.isEnabled(.reader));
}

test "ZISP_LOG names turn on the categories they list and skip unknown and empty names" {
    defer turnEverythingOff();
    log.enableNamed("gc, ,nonsense,compile");

    try testing.expectEqual(logging_compiled_in, log.isEnabled(.gc));
    try testing.expectEqual(logging_compiled_in, log.isEnabled(.compile));
    try testing.expect(!log.isEnabled(.reader));
}

test "ZISP_LOG all turns on every category" {
    defer turnEverythingOff();
    log.enableNamed("all");

    try testing.expectEqual(logging_compiled_in, log.isEnabled(.cli));
    try testing.expectEqual(logging_compiled_in, log.isEnabled(.eval));
}

test "an enabled category hands the sink one line tagged with its name" {
    defer turnEverythingOff();
    var recorder: Recorder = .{};
    defer recorder.deinit();
    recorder.install();
    log.setEnabled(.reader, true);

    log.log(.reader, "read {d} forms", .{3});

    const expected = if (logging_compiled_in) "[reader] read 3 forms\n" else "";
    try testing.expectEqualStrings(expected, recorder.lines.items);
}

test "a disabled category hands the sink nothing" {
    var recorder: Recorder = .{};
    defer recorder.deinit();
    recorder.install();
    turnEverythingOff();

    log.log(.eval, "unseen", .{});

    try testing.expectEqual(@as(usize, 0), recorder.calls);
}

test "a line longer than the limit is cut off and still ends in a newline" {
    defer turnEverythingOff();
    var recorder: Recorder = .{};
    defer recorder.deinit();
    recorder.install();
    log.setEnabled(.cli, true);
    const long: [log.MAX_LINE * 2]u8 = @splat('x');

    log.log(.cli, "{s}", .{&long});

    const expected_length: usize = if (logging_compiled_in) log.MAX_LINE + 1 else 0;
    try testing.expectEqual(expected_length, recorder.lines.items.len);
}

test "with no sink installed a line is dropped" {
    defer turnEverythingOff();
    log.sink = null;
    log.setEnabled(.gc, true);

    log.log(.gc, "dropped", .{});
}

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    interner: symbol_mod.Interner,
    heap: zisp.Heap,
    aw: std.Io.Writer.Allocating,
    ev: Evaluator,

    fn init(allocator: std.mem.Allocator) !*Fixture {
        const fx = try allocator.create(Fixture);
        fx.* = .{
            .arena = std.heap.ArenaAllocator.init(allocator),
            .interner = try symbol_mod.Interner.init(allocator),
            .heap = undefined,
            .aw = std.Io.Writer.Allocating.init(allocator),
            .ev = undefined,
        };
        try symbol_mod.initStandardSymbols(&fx.interner);
        fx.heap = zisp.Heap.init(fx.arena.allocator());
        fx.heap.torture = 0;
        fx.ev = Evaluator.init(allocator, &fx.heap, &fx.interner);
        fx.ev.out = &fx.aw.writer;
        try zisp.eval.registerStandardSpecialForms(&fx.ev);
        try zisp.builtins.registerStandard(&fx.ev);
        return fx;
    }

    fn deinit(self: *Fixture, allocator: std.mem.Allocator) void {
        self.ev.deinit();
        self.aw.deinit();
        self.interner.deinit();
        self.arena.deinit();
        allocator.destroy(self);
    }

    fn evalText(self: *Fixture, text: []const u8) !value.Value {
        var source = zisp.reader.Source.init(text);
        var reader = zisp.reader.Reader.init(&source, &self.heap, &self.interner);
        const form = (try reader.read()) orelse return error.NoForm;
        return self.ev.eval(form);
    }
};

test "binding *trace-output* to a string stream captures the collector's log lines" {
    defer turnEverythingOff();
    const fx = try Fixture.init(testing.allocator);
    defer fx.deinit(testing.allocator);
    log.setEnabled(.gc, true);

    const got = try fx.evalText(
        \\(let ((captured (make-string-output-stream)))
        \\  (let ((*trace-output* captured)) (gc))
        \\  (if (search "[gc] major collection" (get-output-stream-string captured)) :logged :silent))
    );

    const expected = if (logging_compiled_in) "LOGGED" else "SILENT";
    try testing.expectEqualStrings(expected, symbol_mod.symbol(got).name);
}

test "a collection logs nothing when *trace-output* holds no stream" {
    defer turnEverythingOff();
    const fx = try Fixture.init(testing.allocator);
    defer fx.deinit(testing.allocator);
    log.setEnabled(.gc, true);

    const got = try fx.evalText(
        \\(progn (let ((*trace-output* 5)) (gc))
        \\       (progv '(*trace-output*) () (gc))
        \\       (let ((*trace-output* (make-synonym-stream (gensym)))) (gc))
        \\       :finished)
    );

    try testing.expectEqualStrings("FINISHED", symbol_mod.symbol(got).name);
}

test "tearing down the evaluator removes its sink" {
    const fx = try Fixture.init(testing.allocator);
    fx.deinit(testing.allocator);

    try testing.expect(log.sink == null);
}

test "tearing down another evaluator leaves the installed sink in place" {
    var recorder: Recorder = .{};
    defer recorder.deinit();
    const fx = try Fixture.init(testing.allocator);
    recorder.install();
    fx.deinit(testing.allocator);

    try testing.expect(log.sink != null);
}
