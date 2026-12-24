//! Libraries built into the binary that `require` loads by name.

const std = @import("std");
const build_options = @import("build_options");
const value = @import("../runtime/value.zig");
const heap = @import("../runtime/heap.zig");
const function = @import("../eval/function.zig");
const eval_mod = @import("../eval/eval.zig");
const streams = @import("streams.zig");

const Value = value.Value;
const Evaluator = eval_mod.Evaluator;
const Error = function.NativeError;

/// ASDF's source, its files joined as its make-asdf.sh joins them.
/// Empty in a freestanding build, which has no files for ASDF to find.
pub const asdf_source = blk: {
    var joined: []const u8 = "";
    for (build_options.asdf_files) |file| joined = joined ++ @embedFile("asdf/" ++ file);
    break :blk joined;
};

pub fn registerContrib(ev: *Evaluator) !void {
    _ = try ev.defineNative("%CONTRIB-STREAM", &contribStreamFn);
}

/// `(%contrib-stream name)` is a stream reading the source of the built-in
/// library NAME, compared without regard to case, or NIL when there is
/// no such library.
fn contribStreamFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = Evaluator.fromOpaque(p);
    if (args.len != 1) return Error.WrongArgCount;
    if (!heap.isString(args[0])) return ev.typeMismatch(args[0], "STRING");
    const name = try heap.stringUtf8Alloc(ev.allocator, args[0]);
    defer ev.allocator.free(name);
    if (asdf_source.len == 0 or !std.ascii.eqlIgnoreCase(name, "asdf")) return value.NIL;
    var stream = streams.emptyStream(.string, .input);
    stream.input = try ev.heap.allocator.dupe(u8, asdf_source);
    return ev.heap.allocStream(stream);
}
