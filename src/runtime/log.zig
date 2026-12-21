//! Categorical runtime logger.
//!
//! The categories are gc, reader, eval, compile, and cli, each turned on
//! separately.
//!
//! In Debug and ReleaseSafe each call checks an atomic flag that the
//! ZISP_LOG environment variable sets at startup. In ReleaseFast and
//! ReleaseSmall every call site compiles to nothing.
//!
//! A line goes to the installed sink, which an evaluator points at
//! `*trace-output*`. With no sink installed the line is dropped.

const std = @import("std");
const builtin = @import("builtin");

pub const Category = enum {
    gc,
    reader,
    eval,
    compile,
    cli,
};

const N_CATEGORIES = @typeInfo(Category).@"enum".field_names.len;

/// Per-category enabled flags.
var enabled: [N_CATEGORIES]std.atomic.Value(bool) = blk: {
    var arr: [N_CATEGORIES]std.atomic.Value(bool) = undefined;
    for (&arr) |*slot| slot.* = std.atomic.Value(bool).init(false);
    break :blk arr;
};

/// Turn on the categories `list` names, which is what ZISP_LOG holds:
/// comma-separated names, or `all` to enable everything. Unknown names
/// are ignored.
///
pub fn enableNamed(list: []const u8) void {
    var it = std.mem.splitScalar(u8, list, ',');
    while (it.next()) |name| {
        const trimmed = std.mem.trim(u8, name, " \t");
        if (trimmed.len == 0) continue;
        if (std.mem.eql(u8, trimmed, "all")) {
            for (&enabled) |*slot| slot.store(true, .monotonic);
            continue;
        }
        if (categoryFromName(trimmed)) |cat| {
            enabled[@backingInt(cat)].store(true, .monotonic);
        }
    }
}

/// Force a category on/off. Tests use this; production uses enableNamed.
pub fn setEnabled(cat: Category, on: bool) void {
    enabled[@backingInt(cat)].store(on, .monotonic);
}

pub fn isEnabled(cat: Category) bool {
    return switch (builtin.mode) {
        .fast, .small => false,
        .debug, .safe => enabled[@backingInt(cat)].load(.monotonic),
    };
}

/// Where log lines go: one line at a time, ending in its newline.
pub const Sink = struct {
    context: *anyopaque,
    write: *const fn (context: *anyopaque, line: []const u8) void,
};

pub var sink: ?Sink = null;

/// The longest line a sink is handed, not counting the newline. A longer
/// one is cut off.
pub const MAX_LINE = 512;

pub fn log(comptime cat: Category, comptime fmt: []const u8, args: anytype) void {
    if (comptime builtin.mode == .fast or builtin.mode == .small) return;
    if (!isEnabled(cat)) return;
    var buffer: [MAX_LINE + 1]u8 = undefined;
    var line: std.Io.Writer = .fixed(buffer[0..MAX_LINE]);
    line.print("[" ++ @tagName(cat) ++ "] " ++ fmt, args) catch {};
    const length = line.buffered().len;
    buffer[length] = '\n';
    const target = sink orelse return;
    target.write(target.context, buffer[0 .. length + 1]);
}

fn categoryFromName(name: []const u8) ?Category {
    return std.meta.stringToEnum(Category, name);
}
