const std = @import("std");

pub const ExitCode = enum(u8) {
    success = 0,
    user_error = 1,
    internal_error = 2,
    test_failure = 3,
};

/// One unit of batch work, in command-line order.
pub const Op = union(enum) {
    /// `--eval EXPR` — read, evaluate, and print EXPR.
    eval: []const u8,
    /// `--load FILE` — load FILE without printing its forms' values.
    load: []const u8,
};

/// A batch run assembled from the command line.
pub const Plan = struct {
    /// `--eval` / `--load` units, in order. Allocated; free with `deinit`.
    ops: []const Op = &.{},
    /// `--batch` — do not enter the REPL after processing ops/script.
    batch: bool = false,
    /// `--quiet` — suppress the startup banner.
    quiet: bool = false,
    /// `--script FILE` or a bare positional FILE.
    script: ?[]const u8 = null,
    /// Arguments following the script or `--`, bound to
    /// `*command-line-arguments*`.
    script_args: []const []const u8 = &.{},
    /// `--image FILE` — start from a saved image instead of the boot
    /// sources.
    image: ?[]const u8 = null,
    /// `--heap-size SIZE`: the most bytes the heap may hold.
    heap_size: ?usize = null,

    pub fn deinit(self: Plan, allocator: std.mem.Allocator) void {
        allocator.free(self.ops);
    }
};

pub const Action = union(enum) {
    repl: void,
    print_version: void,
    print_help: void,
    user_error: []const u8, // message
    /// `--read-only FILE` — parse every form in FILE, report a one-line
    /// summary, exit non-zero on any parse failure. Used by the reader-only
    /// ansi-test sweep to measure parse-rate.
    read_only: []const u8,
    /// A batch run: `--eval` / `--load` / `--script`, optionally followed by
    /// the REPL unless `--batch` was given.
    run: Plan,
};

/// Parse argv (minus the program name) into an Action. The `run` variant owns
/// an allocated `ops` slice; the caller frees it via `Plan.deinit`.
pub fn parseArgs(allocator: std.mem.Allocator, args: []const []const u8) std.mem.Allocator.Error!Action {
    if (args.len == 0) return .repl;

    var ops: std.ArrayList(Op) = .empty;
    errdefer ops.deinit(allocator);

    var batch = false;
    var image: ?[]const u8 = null;
    var heap_size: ?usize = null;
    var quiet = false;
    var script: ?[]const u8 = null;
    var script_args: []const []const u8 = &.{};

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--version")) {
            ops.deinit(allocator);
            return .print_version;
        }
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            ops.deinit(allocator);
            return .print_help;
        }
        if (std.mem.eql(u8, arg, "--read-only")) {
            ops.deinit(allocator);
            if (i + 1 >= args.len) return .{ .user_error = "--read-only requires a path" };
            return .{ .read_only = args[i + 1] };
        }
        if (std.mem.eql(u8, arg, "--eval") or std.mem.eql(u8, arg, "-e")) {
            if (i + 1 >= args.len) {
                ops.deinit(allocator);
                return .{ .user_error = "--eval requires an expression" };
            }
            try ops.append(allocator, .{ .eval = args[i + 1] });
            i += 1;
            continue;
        }
        if (std.mem.eql(u8, arg, "--load") or std.mem.eql(u8, arg, "-l")) {
            if (i + 1 >= args.len) {
                ops.deinit(allocator);
                return .{ .user_error = "--load requires a path" };
            }
            try ops.append(allocator, .{ .load = args[i + 1] });
            i += 1;
            continue;
        }
        if (std.mem.eql(u8, arg, "--batch")) {
            batch = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--image")) {
            if (i + 1 >= args.len) {
                ops.deinit(allocator);
                return .{ .user_error = "--image requires a path" };
            }
            image = args[i + 1];
            i += 1;
            continue;
        }
        if (std.mem.eql(u8, arg, "--heap-size")) {
            const size = if (i + 1 < args.len) parseByteSize(args[i + 1]) else null;
            if (size == null) {
                ops.deinit(allocator);
                return .{ .user_error = "--heap-size requires a size such as 512MB" };
            }
            heap_size = size;
            i += 1;
            continue;
        }
        if (std.mem.eql(u8, arg, "--quiet") or std.mem.eql(u8, arg, "-q")) {
            quiet = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--script")) {
            if (i + 1 >= args.len) {
                ops.deinit(allocator);
                return .{ .user_error = "--script requires a path" };
            }
            script = args[i + 1];
            script_args = args[i + 2 ..];
            break;
        }
        if (std.mem.eql(u8, arg, "--")) {
            script_args = args[i + 1 ..];
            break;
        }
        if (arg.len > 1 and arg[0] == '-') {
            ops.deinit(allocator);
            return .{ .user_error = arg };
        }
        // A bare positional is the script; everything after it is its args.
        script = arg;
        script_args = args[i + 1 ..];
        break;
    }

    const ops_slice = try ops.toOwnedSlice(allocator);
    if (ops_slice.len == 0 and script == null and script_args.len == 0 and !batch and !quiet and image == null and heap_size == null) {
        allocator.free(ops_slice);
        return .repl;
    }
    return .{ .run = .{
        .ops = ops_slice,
        .batch = batch,
        .quiet = quiet,
        .script = script,
        .script_args = script_args,
        .image = image,
        .heap_size = heap_size,
    } };
}

/// The bytes a size such as `512MB` names: a whole number followed by
/// KB, MB or GB for that many units of 1024, 1024^2 or 1024^3 bytes, or
/// by nothing for bytes. Null for anything else, and for zero.
pub fn parseByteSize(text: []const u8) ?usize {
    const units = [_]struct { suffix: []const u8, shift: std.math.Log2Int(usize) }{
        .{ .suffix = "KB", .shift = 10 },
        .{ .suffix = "MB", .shift = 20 },
        .{ .suffix = "GB", .shift = 30 },
    };
    var digits = text;
    var shift: std.math.Log2Int(usize) = 0;
    for (units) |unit| {
        if (std.ascii.endsWithIgnoreCase(text, unit.suffix)) {
            digits = text[0 .. text.len - unit.suffix.len];
            shift = unit.shift;
        }
    }
    const count = std.fmt.parseUnsigned(usize, digits, 10) catch return null;
    if (count == 0) return null;
    const bytes = std.math.shlExact(usize, count, shift) catch return null;
    return bytes;
}

pub const HELP_TEXT =
    \\zisp — Common Lisp implementation in Zig
    \\
    \\USAGE:
    \\    zisp [OPTIONS] [FILE [ARGS...]]
    \\
    \\OPTIONS:
    \\    --version           Print version and exit
    \\    --help, -h          Print this message and exit
    \\    --eval EXPR, -e     Read, evaluate, and print EXPR (repeatable)
    \\    --load FILE, -l     Load FILE (repeatable)
    \\    --script FILE       Run FILE as a script; remaining args bound to
    \\                        *command-line-arguments*
    \\    --batch             Process options and exit; no REPL
    \\    --quiet, -q         Suppress the startup banner
    \\    --read-only FILE    Parse FILE without evaluating; report parse-rate
    \\    --image FILE        Start from an image ext:save-image wrote
    \\    --heap-size SIZE    Limit the heap to SIZE, such as 512MB or 2GB
    \\                        (default: half the machine's memory)
    \\    --                  End of options; remaining args bound to
    \\                        *command-line-arguments*
    \\
    \\See https://zisp.org/docs/cli for the full reference.
    \\
;

/// Writes a plain message to stderr without involving the I/O writer machinery.
/// Used by main() before there's any Lisp state to manage.
pub fn write(comptime fmt: []const u8, args: anytype) void {
    std.debug.print(fmt, args);
}
