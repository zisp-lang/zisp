const std = @import("std");
const builtin = @import("builtin");
const zisp = @import("zisp");
const cli = @import("cli");

/// Evaluation runs on a thread with a stack large enough for deep
/// recursion, which the main thread's, set by the system, is not.
pub fn main(init: std.process.Init) !u8 {
    if (comptime builtin.single_threaded) return run(init);
    var result: anyerror!u8 = undefined;
    const thread = try std.Thread.spawn(.{ .stack_size = zisp.eval.stack_budget.EVALUATION_STACK_BYTES }, runInto, .{ init, &result });
    thread.join();
    return result;
}

fn runInto(init: std.process.Init, result: *anyerror!u8) void {
    result.* = run(init);
}

fn run(init: std.process.Init) !u8 {
    if (init.environ_map.get("ZISP_LOG")) |list| zisp.log.enableNamed(list);

    var iter = try std.process.Args.Iterator.initAllocator(init.minimal.args, init.gpa);
    defer iter.deinit();

    _ = iter.next(); // program name

    const embedded = try zisp.builtins.image.embeddedImage(init.io, init.gpa);
    defer if (embedded) |image| init.gpa.free(image.bytes);
    const start: zisp.repl.Repl.Start = if (embedded) |image| .{ .bytes = image.bytes } else .boot;
    if (embedded) |image| if (image.toplevel) {
        var args: std.ArrayList([]const u8) = .empty;
        defer args.deinit(init.gpa);
        while (iter.next()) |arg| try args.append(init.gpa, arg);
        return runToplevel(init.gpa, init.io, image.bytes, args.items);
    };

    var buf: [64][]const u8 = undefined;
    var n: usize = 0;
    while (iter.next()) |arg| : (n += 1) {
        if (n >= buf.len) {
            cli.write("zisp: too many arguments (max {d})\n", .{buf.len});
            return @backingInt(cli.ExitCode.user_error);
        }
        buf[n] = arg;
    }

    const action = try cli.parseArgs(init.gpa, buf[0..n]);
    return switch (action) {
        .print_version => printToStdout(init.io, "zisp {s}\n", .{zisp.build_options.version}),
        .print_help => printToStdout(init.io, "{s}", .{cli.HELP_TEXT}),
        .user_error => |msg| blk: {
            cli.write("zisp: {s}\nTry 'zisp --help' for usage.\n", .{msg});
            break :blk @backingInt(cli.ExitCode.user_error);
        },
        .read_only => |path| readOnlyMode(init.gpa, init.io, path),
        .repl => replMode(init.gpa, init.io, start),
        .run => |plan| blk: {
            defer plan.deinit(init.gpa);
            break :blk runPlan(init.gpa, init.io, plan, start);
        },
    };
}

/// Execute a batch plan: run each `--eval` / `--load` op in order, then a
/// script if present, then drop into the REPL unless `--batch` was given.
fn runPlan(gpa: std.mem.Allocator, io: std.Io, plan: cli.Plan, start: zisp.repl.Repl.Start) !u8 {
    var out_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.Writer.initStreaming(std.Io.File.stdout(), io, &out_buf);
    const out = &stdout_writer.interface;

    const from: zisp.repl.Repl.Start = if (plan.image) |path| .{ .path = path } else start;
    var repl = zisp.repl.Repl.start(gpa, out, io, from) catch |e| {
        cli.write("zisp: cannot start from {s}: {s}\n", .{ startName(from), @errorName(e) });
        return @backingInt(cli.ExitCode.user_error);
    };
    defer repl.deinit();
    repl.ev.heap.limit = plan.heap_size orelse defaultHeapLimit();

    var stderr_writer = std.Io.File.Writer.initStreaming(std.Io.File.stderr(), io, &.{});
    repl.ev.warn_out = &stderr_writer.interface;

    var in_buf: [4096]u8 = undefined;
    var stdin_reader = std.Io.File.Reader.initStreaming(std.Io.File.stdin(), io, &in_buf);
    var editor: ?LineEditor = null;
    defer if (comptime line_editing) if (editor) |*line_editor| line_editor.deinit();
    repl.ev.console_source = try consoleSource(gpa, io, out, &in_buf, &stdin_reader, &editor);

    for (plan.ops) |op| {
        const result = switch (op) {
            .eval => |expr| repl.evalForms(expr, true),
            .load => |path| repl.loadFile(path),
        };
        result catch |e| {
            if (e == error.Quit) break;
            try out.flush();
            reportError(repl, io, e);
            return @backingInt(cli.ExitCode.user_error);
        };
    }

    if (repl.ev.quit_code == null) {
        if (plan.script) |path| {
            try bindCommandLineArgs(repl, plan.script_args);
            repl.loadScript(path) catch |e| {
                if (e != error.Quit) {
                    try out.flush();
                    reportError(repl, io, e);
                    return @backingInt(cli.ExitCode.user_error);
                }
            };
        }
    }

    if (repl.ev.quit_code) |code| {
        try out.flush();
        return code;
    }

    if (!plan.batch and plan.script == null) {
        if (!plan.quiet) try out.print("zisp {s}\n", .{zisp.build_options.version});
        try runInteractive(repl, out);
        if (repl.ev.quit_code) |code| {
            try out.flush();
            return code;
        }
    }

    try out.flush();
    return @backingInt(cli.ExitCode.success);
}

fn startName(from: zisp.repl.Repl.Start) []const u8 {
    return switch (from) {
        .boot => "the boot sources",
        .path => |path| path,
        .bytes => "the image in this executable",
    };
}

/// Start from the image saved in this executable and call its toplevel
/// function with `*command-line-arguments*` bound to `args`.
fn runToplevel(gpa: std.mem.Allocator, io: std.Io, image: []const u8, args: []const []const u8) !u8 {
    var out_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.Writer.initStreaming(std.Io.File.stdout(), io, &out_buf);
    const out = &stdout_writer.interface;

    var repl = zisp.repl.Repl.start(gpa, out, io, .{ .bytes = image }) catch |e| {
        cli.write("zisp: cannot start from {s}: {s}\n", .{ startName(.{ .bytes = image }), @errorName(e) });
        return @backingInt(cli.ExitCode.user_error);
    };
    defer repl.deinit();
    repl.ev.heap.limit = defaultHeapLimit();

    var stderr_writer = std.Io.File.Writer.initStreaming(std.Io.File.stderr(), io, &.{});
    repl.ev.warn_out = &stderr_writer.interface;

    var in_buf: [4096]u8 = undefined;
    var stdin_reader = std.Io.File.Reader.initStreaming(std.Io.File.stdin(), io, &in_buf);
    repl.ev.console_source = &stdin_reader.interface;

    try bindCommandLineArgs(repl, args);
    repl.evalForms("(funcall common-lisp::%image-toplevel)", false) catch |e| {
        if (e != error.Quit) {
            try out.flush();
            reportError(repl, io, e);
            return @backingInt(cli.ExitCode.user_error);
        }
    };
    try out.flush();
    return repl.ev.quit_code orelse @backingInt(cli.ExitCode.success);
}

fn printToStdout(io: std.Io, comptime fmt: []const u8, args: anytype) !u8 {
    var stdout_writer = std.Io.File.Writer.initStreaming(std.Io.File.stdout(), io, &.{});
    try stdout_writer.interface.print(fmt, args);
    return @backingInt(cli.ExitCode.success);
}

/// Print a failed batch op's condition report to stderr.
fn reportError(repl: *zisp.repl.Repl, io: std.Io, e: anyerror) void {
    var stderr_writer = std.Io.File.Writer.initStreaming(std.Io.File.stderr(), io, &.{});
    const w = &stderr_writer.interface;
    w.writeAll("zisp: error: ") catch return;
    repl.writeFailure(e, w) catch w.writeAll(@errorName(e)) catch return;
    w.writeAll("\n") catch return;
}

/// Bind `*command-line-arguments*` to a list of the script's arguments.
fn bindCommandLineArgs(repl: *zisp.repl.Repl, script_args: []const []const u8) !void {
    var builder = repl.ev.heap.listBuilder();
    for (script_args) |arg| {
        try builder.append(try repl.ev.heap.allocString(arg));
    }
    const list = builder.finish();
    const sym = try repl.ev.interner.internIn(repl.ev.interner.ext, "*COMMAND-LINE-ARGUMENTS*");
    zisp.symbol.symbol(sym).value_cell = list;
}

/// The heap limit when `--heap-size` gives none: half the machine's
/// memory, or none where the system does not say how much it has.
fn defaultHeapLimit() ?usize {
    if (comptime builtin.os.tag == .wasi) return null;
    const total = std.process.totalSystemMemory() catch return null;
    return std.math.cast(usize, total / 2);
}

/// Read all of stdin and feed it to the REPL.
fn replMode(gpa: std.mem.Allocator, io: std.Io, start: zisp.repl.Repl.Start) !u8 {
    var out_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.Writer.initStreaming(std.Io.File.stdout(), io, &out_buf);
    const out = &stdout_writer.interface;

    try out.print("zisp {s}\n", .{zisp.build_options.version});

    var repl = try zisp.repl.Repl.start(gpa, out, io, start);
    defer repl.deinit();
    repl.ev.heap.limit = defaultHeapLimit();

    var stderr_writer = std.Io.File.Writer.initStreaming(std.Io.File.stderr(), io, &.{});
    repl.ev.warn_out = &stderr_writer.interface;

    var in_buf: [4096]u8 = undefined;
    var stdin_reader = std.Io.File.Reader.initStreaming(std.Io.File.stdin(), io, &in_buf);
    var editor: ?LineEditor = null;
    defer if (comptime line_editing) if (editor) |*line_editor| line_editor.deinit();
    repl.ev.console_source = try consoleSource(gpa, io, out, &in_buf, &stdin_reader, &editor);

    try runInteractive(repl, out);
    try out.flush();
    return repl.ev.quit_code orelse @backingInt(cli.ExitCode.success);
}

const line_editing = builtin.os.tag != .wasi;
const interrupt_signal = builtin.os.tag != .wasi;
const LineEditor = if (line_editing) zisp.line_editor.LineEditor else void;

/// The REPL's console input: lines edited at the terminal when standard
/// input and output are both terminals, otherwise standard input as it
/// comes.
fn consoleSource(
    gpa: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    buffer: []u8,
    stdin_reader: *std.Io.File.Reader,
    editor: *?LineEditor,
) !*std.Io.Reader {
    if (comptime line_editing) {
        const stdin = std.Io.File.stdin();
        if (try stdin.isTty(io) and try std.Io.File.stdout().isTty(io)) {
            editor.* = .init(gpa, stdin.handle, out, buffer);
            return &editor.*.?.interface;
        }
    }
    return &stdin_reader.interface;
}

fn runInteractive(repl: *zisp.repl.Repl, out: *std.Io.Writer) !void {
    if (comptime interrupt_signal) _ = zisp.interrupt.catchInterruptSignal();
    try repl.run("");
    try out.flush();
}

/// Reads `path`, hands the bytes to `zisp.read_all.parseAll`, and prints
/// a one-line summary tailored for `tests/run-ansi.sh`'s grep aggregation.
fn readOnlyMode(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !u8 {
    const file = std.Io.Dir.cwd().openFile(io, path, .{}) catch |e| {
        cli.write("FAIL {s}: {s}\n", .{ path, @errorName(e) });
        return @backingInt(cli.ExitCode.user_error);
    };
    defer file.close(io);

    var read_buf: [4096]u8 = undefined;
    var file_reader = std.Io.File.Reader.init(file, io, &read_buf);
    var source_list: std.ArrayList(u8) = .empty;
    defer source_list.deinit(gpa);
    file_reader.interface.appendRemainingUnlimited(gpa, &source_list) catch |e| {
        cli.write("FAIL {s}: {s}\n", .{ path, @errorName(e) });
        return @backingInt(cli.ExitCode.internal_error);
    };

    const outcome = try zisp.read_all.parseAll(gpa, source_list.items, path);
    switch (outcome) {
        .ok => |forms| {
            cli.write("OK {s} forms={d}\n", .{ path, forms });
            return @backingInt(cli.ExitCode.success);
        },
        .fail => |info| {
            cli.write(
                "FAIL {s}:{d}:{d} {s} after {d} forms\n",
                .{ path, info.pos.line, info.pos.column, @errorName(info.err), info.forms },
            );
            return @backingInt(cli.ExitCode.test_failure);
        },
    }
}
