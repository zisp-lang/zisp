//! Backtraces, read from corpora whose source positions are recorded.
//!
//! Each file under `tests/lisp/` named here is read with a position table
//! under its own name, so the positions a backtrace reports can be
//! written into the cases. Every top-level form must evaluate to T.

const std = @import("std");
const testing = std.testing;
const zisp = @import("zisp");
const value = zisp.value;
const symbol_mod = zisp.symbol;
const Evaluator = zisp.eval.Evaluator;

fn runCorpus(file: []const u8, text: []const u8) !u32 {
    return runCorpusWith(file, text, &.{});
}

/// Run a corpus with the functions named in `native` compiled to machine
/// code once its first form has defined them.
fn runCorpusWith(file: []const u8, text: []const u8, native: []const []const u8) !u32 {
    const gpa = testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var interner = try symbol_mod.Interner.init(gpa);
    defer interner.deinit();
    try symbol_mod.initStandardSymbols(&interner);
    var heap = zisp.Heap.init(arena.allocator());
    var ev = Evaluator.init(gpa, &heap, &interner);
    defer ev.deinit();
    try zisp.eval.registerStandardSpecialForms(&ev);
    try zisp.builtins.registerStandard(&ev);

    var tk = zisp.reader.Source.init(text);
    var rd = zisp.reader.Reader.initFull(
        &tk,
        &heap,
        &interner,
        try ev.sourcePositions(),
        file,
    );
    var checked: u32 = 0;
    while (try rd.read()) |form| {
        checked += 1;
        const got = ev.eval(form) catch |e| {
            std.debug.print("{s} form {d}: eval error {s}\n", .{ file, checked, @errorName(e) });
            return e;
        };
        if (!got.equalsRaw(value.T)) {
            std.debug.print("{s} form {d}: expected T\n", .{ file, checked });
            return error.TestUnexpectedResult;
        }
        if (checked == 1) {
            for (native) |name| try compileToNativeCode(&ev, &interner, name);
        }
    }
    return checked;
}

fn compileToNativeCode(ev: *Evaluator, interner: *symbol_mod.Interner, name: []const u8) !void {
    const setting = symbol_mod.symbol(try interner.internExtension("*NATIVE-CODE*"));
    const outer = setting.value_cell;
    setting.value_cell = value.T;
    defer setting.value_cell = outer;
    var text: [128]u8 = undefined;
    const source = try std.fmt.bufPrint(&text, "(progn (compile '{s}) (cl::%native-function-p #'{s}))", .{ name, name });
    var tk = zisp.reader.Source.init(source);
    var rd = zisp.reader.Reader.init(&tk, ev.heap, interner);
    const made = try ev.eval((try rd.read()).?);
    if (!made.equalsRaw(value.T)) {
        std.debug.print("{s} has no machine code\n", .{name});
        return error.TestUnexpectedResult;
    }
}

test "a backtrace lists every call of a recursion with its arguments and place" {
    const checked = try runCorpus("backtrace-corpus.lisp", @embedFile("../lisp/backtrace-corpus.lisp"));
    try testing.expectEqual(@as(u32, 11), checked);
}

test "a backtrace lists every call of a recursion compiled to machine code with its arguments and place" {
    const checked = try runCorpusWith("backtrace-corpus.lisp", @embedFile("../lisp/backtrace-corpus.lisp"), &.{"DESCEND"});
    try testing.expectEqual(@as(u32, 11), checked);
}

test "a backtrace places a call a macro built where the macro was called, into machine code too" {
    const checked = try runCorpusWith("backtrace-macroexpand.lisp", @embedFile("../lisp/backtrace-macroexpand.lisp"), &.{ "SINK", "PASS" });
    try testing.expectEqual(@as(u32, 6), checked);
}

test "a backtrace places a call a macro built where the macro was called" {
    const checked = try runCorpus("backtrace-macroexpand.lisp", @embedFile("../lisp/backtrace-macroexpand.lisp"));
    try testing.expectEqual(@as(u32, 6), checked);
}

test "a backtrace lists the calls tail calls replaced, eight at most for one call" {
    const checked = try runCorpus("backtrace-tail-calls.lisp", @embedFile("../lisp/backtrace-tail-calls.lisp"));
    try testing.expectEqual(@as(u32, 6), checked);
}

test "the variables of the call that signaled, outermost binding first" {
    const checked = try runCorpus("frame-locals.lisp", @embedFile("../lisp/frame-locals.lisp"));
    try testing.expectEqual(@as(u32, 17), checked);
}
