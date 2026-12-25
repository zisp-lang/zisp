//! The natives `src/lisp/zig.lisp` builds `comptime-eval` on: running a
//! program, reading the environment, hashing a cache key, and the Zig
//! source of the comptime printer.

const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const value = @import("../runtime/value.zig");
const heap = @import("../runtime/heap.zig");
const function = @import("../eval/function.zig");
const eval_mod = @import("../eval/eval.zig");
const pipes = @import("pipes.zig");
const streams = @import("streams.zig");

const Value = value.Value;
const Evaluator = eval_mod.Evaluator;
const Error = function.NativeError;

/// Freestanding and WASI builds cannot start a process.
pub const available = !build_options.freestanding and builtin.os.tag != .wasi;

pub const printer_source = @embedFile("../zig/zisp_lisp.zig");

fn evaluator(p: *anyopaque) *Evaluator {
    return Evaluator.fromOpaque(p);
}

pub fn registerZig(ev: *Evaluator) !void {
    if (!available) return;
    function.asFunction(try ev.defineNative("%RUN-PROGRAM", &runProgramFn)).preserves_values = true;
    function.asFunction(try ev.defineNative("%RUN-ON-TERMINAL", &runOnTerminalFn)).preserves_values = true;
    function.asFunction(try ev.defineNative("%PROCESS-LAUNCH", &processLaunchFn)).preserves_values = true;
    function.asFunction(try ev.defineNative("%PROCESS-POLL", &processPollFn)).preserves_values = true;
    function.asFunction(try ev.defineNative("%PROCESS-REAP", &processReapFn)).preserves_values = true;
    function.asFunction(try ev.defineNative("%PROCESS-PUMP", &processPumpFn)).preserves_values = true;
    _ = try ev.defineNative("%PROCESS-KILL", &processKillFn);
    _ = try ev.defineNative("%MAKE-PIPE-STREAM", &makePipeStreamFn);
    function.asFunction(try ev.defineNative("%TCP-CONNECT", &tcpConnectFn)).preserves_values = true;
    _ = try ev.defineNative("%GETENV", &getenvFn);
    _ = try ev.defineNative("%SHA256-HEX", &sha256HexFn);
    _ = try ev.defineNative("%ZIG-PRINTER-SOURCE", &printerSourceFn);
}

fn stringArg(ev: *Evaluator, v: Value) Error![]u8 {
    if (!heap.isString(v)) return Error.TypeError;
    return heap.stringUtf8Alloc(ev.allocator, v);
}

fn commandLine(ev: *Evaluator, program: Value, arguments: Value) Error!std.ArrayList([]const u8) {
    var argv: std.ArrayList([]const u8) = .empty;
    errdefer freeCommandLine(ev, &argv);
    try argv.append(ev.allocator, try stringArg(ev, program));
    var rest = arguments;
    while (rest.isCons()) : (rest = heap.cdr(rest)) {
        try argv.append(ev.allocator, try stringArg(ev, heap.car(rest)));
    }
    if (!rest.equalsRaw(value.NIL)) return Error.TypeError;
    return argv;
}

fn freeCommandLine(ev: *Evaluator, argv: *std.ArrayList([]const u8)) void {
    for (argv.items) |arg| ev.allocator.free(arg);
    argv.deinit(ev.allocator);
}

fn exitCode(term: std.process.Child.Term) i64 {
    return switch (term) {
        .exited => |exit_code| exit_code,
        .signal => |signal| 128 + @as(i64, @backingInt(signal)),
        // The wait asks only for exits, so stops and continues are never reported.
        .stopped, .unknown => unreachable,
    };
}

/// `(%run-on-terminal program arguments)` runs `program` with the list
/// of strings `arguments` on zisp's own standard input, output and error,
/// waits for it, and returns its exit code. A program that cannot be
/// started returns NIL and the reason as the second value.
fn runOnTerminalFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 2) return Error.WrongArgCount;
    const io = ev.io orelse return Error.FileError;
    var argv = try commandLine(ev, args[0], args[1]);
    defer freeCommandLine(ev, &argv);

    var child = std.process.spawn(io, .{ .argv = argv.items }) catch |err| {
        return ev.setValues(&.{ value.NIL, try ev.heap.allocString(@errorName(err)) });
    };
    const term = child.wait(io) catch |err| {
        return ev.setValues(&.{ value.NIL, try ev.heap.allocString(@errorName(err)) });
    };
    return ev.setValues(&.{ Value.fromFixnum(exitCode(term)), value.NIL });
}

/// `(%run-program program arguments directory)` runs `program` with the
/// list of strings `arguments` in `directory`, waits for it, and returns
/// the exit code, standard output and standard error. A program that
/// cannot be started returns NIL and the reason as the third value. A
/// program ended by a signal returns 128 plus the signal number, as a
/// shell reports it.
fn runProgramFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 3) return Error.WrongArgCount;
    const io = ev.io orelse return Error.FileError;

    var argv = try commandLine(ev, args[0], args[1]);
    defer freeCommandLine(ev, &argv);
    const directory = try stringArg(ev, args[2]);
    defer ev.allocator.free(directory);

    const result = std.process.run(ev.allocator, io, .{
        .argv = argv.items,
        .cwd = .{ .path = directory },
    }) catch |err| {
        const reason = try ev.heap.allocString(@errorName(err));
        return ev.setValues(&.{ value.NIL, value.NIL, reason });
    };
    defer ev.allocator.free(result.stdout);
    defer ev.allocator.free(result.stderr);

    const code = exitCode(result.term);
    var held = ev.heap.protect();
    defer held.close();
    try held.push(try ev.heap.allocString(result.stdout));
    try held.push(try ev.heap.allocString(result.stderr));
    return ev.setValues(&.{ Value.fromFixnum(code), held.items()[0], held.items()[1] });
}

/// Where a started program's standard input, output or error goes.
const Redirect = union(enum) {
    /// The null device.
    ignore,
    /// A pipe whose other end zisp holds.
    pipe,
    /// A file: read for input, added to for output.
    path: []u8,
    /// Wherever standard output goes, for standard error.
    output,
};

/// NIL, `:pipe`, `:output` or a file name.
fn redirectArg(ev: *Evaluator, v: Value) Error!Redirect {
    if (v.equalsRaw(value.NIL)) return .ignore;
    if (heap.isString(v)) return .{ .path = try stringArg(ev, v) };
    if (v.equalsRaw(try ev.interner.internKeyword("PIPE"))) return .pipe;
    if (v.equalsRaw(try ev.interner.internKeyword("OUTPUT"))) return .output;
    return Error.TypeError;
}

fn fdValue(fd: ?i32) Value {
    return if (fd) |open| Value.fromFixnum(open) else value.NIL;
}

fn fdArg(v: Value) Error!?i32 {
    if (v.equalsRaw(value.NIL)) return null;
    if (!v.isFixnum()) return Error.TypeError;
    return @intCast(v.toFixnum());
}

/// `(%process-launch program arguments directory input output error)`
/// starts `program` with the list of strings `arguments` in `directory`
/// and returns its process id and the zisp ends of the pipes asked for,
/// as file descriptors: its input, output and error. INPUT, OUTPUT and
/// ERROR are each NIL for the null device, `:pipe`, or a file name, and
/// ERROR can be `:output`. A program that cannot be started returns NIL
/// and the reason.
fn processLaunchFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 6) return Error.WrongArgCount;
    const io = ev.io orelse return Error.FileError;

    var argv = try commandLine(ev, args[0], args[1]);
    defer freeCommandLine(ev, &argv);
    const directory = try stringArg(ev, args[2]);
    defer ev.allocator.free(directory);
    var redirects: [3]Redirect = undefined;
    var parsed: usize = 0;
    defer for (redirects[0..parsed]) |redirect| switch (redirect) {
        .path => |path| ev.allocator.free(path),
        else => {},
    };
    for (args[3..6], 0..) |spec, index| {
        redirects[index] = try redirectArg(ev, spec);
        parsed += 1;
    }
    if (redirects[0] == .output or redirects[1] == .output) return Error.TypeError;

    // The end each stream of the program is attached to, and the end of
    // each pipe zisp keeps.
    var child_ends = [3]?i32{ null, null, null };
    var zisp_ends = [3]?i32{ null, null, null };
    defer for (child_ends, 0..) |open_fd, index| {
        const shared = index == 2 and redirects[2] == .output;
        if (open_fd) |fd| if (!shared) pipes.close(fd);
    };
    var started = false;
    defer if (!started) for (zisp_ends) |open_fd| if (open_fd) |fd| pipes.close(fd);

    for (redirects, 0..) |redirect, index| {
        const reading = index == 0;
        switch (redirect) {
            .ignore => {},
            .output => child_ends[2] = child_ends[1],
            .path => |path| child_ends[index] = pipes.openFile(path, !reading) catch {
                return launchFailure(ev, "FileNotFound");
            },
            .pipe => {
                const ends = pipes.open() catch return launchFailure(ev, "ProcessFdQuotaExceeded");
                child_ends[index] = if (reading) ends[0] else ends[1];
                zisp_ends[index] = if (reading) ends[1] else ends[0];
            },
        }
    }

    var stdio: [3]std.process.SpawnOptions.StdIo = undefined;
    for (&stdio, child_ends) |*slot, open_fd| {
        slot.* = if (open_fd) |fd| .{ .file = .{ .handle = fd, .flags = .{ .nonblocking = false } } } else .ignore;
    }
    const child = std.process.spawn(io, .{
        .argv = argv.items,
        .cwd = .{ .path = directory },
        .stdin = stdio[0],
        .stdout = stdio[1],
        .stderr = stdio[2],
    }) catch |err| return launchFailure(ev, @errorName(err));
    started = true;
    return ev.setValues(&.{
        Value.fromFixnum(child.id.?),
        fdValue(zisp_ends[0]),
        fdValue(zisp_ends[1]),
        fdValue(zisp_ends[2]),
    });
}

fn launchFailure(ev: *Evaluator, reason: []const u8) Error!Value {
    return ev.setValues(&.{ value.NIL, try ev.heap.allocString(reason) });
}

/// How a program ended as two values: `:exited` and its exit code, or
/// `:signaled` and the signal number. NIL while it runs.
fn endingValues(ev: *Evaluator, ending: pipes.Ending) Error!Value {
    return switch (ending) {
        .running => ev.setValues(&.{value.NIL}),
        .exited => |code| ev.setValues(&.{ try ev.interner.internKeyword("EXITED"), Value.fromFixnum(code) }),
        .signaled => |signal| ev.setValues(&.{ try ev.interner.internKeyword("SIGNALED"), Value.fromFixnum(signal) }),
    };
}

fn pidArg(ev: *Evaluator, args: []const Value) Error!i32 {
    if (!args[0].isFixnum() or args[0].toFixnum() <= 0) return ev.typeMismatch(args[0], "UNSIGNED-BYTE");
    return @intCast(args[0].toFixnum());
}

fn noChild(ev: *Evaluator, pid: Value) Error {
    var held = ev.heap.protect();
    defer held.close();
    try held.push(pid);
    ev.noteReport("There is no program ~D started by zisp to wait for.", held.items());
    return Error.FileError;
}

/// `(%process-poll pid)` is how the program `pid` ended, or NIL while it
/// runs.
fn processPollFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    const ending = pipes.wait(try pidArg(ev, args), false) catch return noChild(ev, args[0]);
    return endingValues(ev, ending);
}

/// `(%process-reap pid)` waits for the program `pid` to end and returns
/// how it ended.
fn processReapFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    const ending = pipes.wait(try pidArg(ev, args), true) catch return noChild(ev, args[0]);
    return endingValues(ev, ending);
}

/// `(%process-kill pid signal)` sends the signal numbered `signal` to the
/// program `pid`: T, or NIL when it cannot be signaled.
fn processKillFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 2) return Error.WrongArgCount;
    const pid = try pidArg(ev, args);
    if (!args[1].isFixnum() or args[1].toFixnum() <= 0 or args[1].toFixnum() > 64) {
        return ev.typeMismatch(args[1], "(INTEGER 1 64)");
    }
    return if (pipes.kill(pid, @intCast(args[1].toFixnum()))) value.T else value.NIL;
}

/// `(%process-pump input-fd text output-fd error-fd)` writes the string
/// `text` to `input-fd` while reading `output-fd` and `error-fd` to their
/// ends, closes all three, and returns what the two held as strings. Any
/// of the three can be NIL, and so is what a NIL one held.
fn processPumpFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 4) return Error.WrongArgCount;
    const input_fd = try fdArg(args[0]);
    const output_fd = try fdArg(args[2]);
    const error_fd = try fdArg(args[3]);
    const text = if (args[1].equalsRaw(value.NIL)) try ev.allocator.alloc(u8, 0) else try stringArg(ev, args[1]);
    defer ev.allocator.free(text);
    var output: std.ArrayList(u8) = .empty;
    defer output.deinit(ev.allocator);
    var errors: std.ArrayList(u8) = .empty;
    defer errors.deinit(ev.allocator);
    pipes.pump(ev.allocator, input_fd, text, output_fd, error_fd, &output, &errors) catch |e| switch (e) {
        error.OutOfMemory => return Error.OutOfMemory,
        error.FileError => return Error.FileError,
    };
    var held = ev.heap.protect();
    defer held.close();
    try held.push(if (output_fd == null) value.NIL else try ev.heap.allocString(output.items));
    try held.push(if (error_fd == null) value.NIL else try ev.heap.allocString(errors.items));
    return ev.setValues(&.{ held.items()[0], held.items()[1] });
}

/// `(%make-pipe-stream fd direction)` is a character stream over the pipe
/// end `fd`, for reading when DIRECTION is `:input` and for writing when
/// it is `:output`. Closing the stream closes the pipe.
fn makePipeStreamFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 2) return Error.WrongArgCount;
    const fd = try fdArg(args[0]) orelse return Error.TypeError;
    const reading = args[1].equalsRaw(try ev.interner.internKeyword("INPUT"));
    if (!reading and !args[1].equalsRaw(try ev.interner.internKeyword("OUTPUT"))) return Error.TypeError;
    var stream = streams.emptyStream(.file, if (reading) .input else .output);
    stream.fd = fd;
    return ev.heap.allocStream(stream);
}

/// `(%tcp-connect host port)` is a binary stream of octets over a TCP
/// connection to `port` on `host`, for reading and writing. When no
/// connection is made it returns NIL and the reason as the second value.
fn tcpConnectFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 2) return Error.WrongArgCount;
    if (!args[1].isFixnum() or args[1].toFixnum() < 0 or args[1].toFixnum() > std.math.maxInt(u16)) return Error.TypeError;
    const host = try stringArg(ev, args[0]);
    defer ev.allocator.free(host);
    const host_z = try ev.allocator.dupeSentinel(u8, host, 0);
    defer ev.allocator.free(host_z);
    const fd = pipes.connect(host_z, @intCast(args[1].toFixnum())) catch |e| return launchFailure(ev, switch (e) {
        error.HostNotFound => "the host name was not found",
        error.ConnectionFailed => "the connection was refused or could not be made",
    });
    var stream = streams.emptyStream(.file, .io);
    stream.element = .unsigned_byte;
    stream.fd = fd;
    return ev.setValues(&.{try ev.heap.allocStream(stream)});
}

/// `(%getenv name)` is the value of the environment variable `name`, or
/// NIL when it is not set.
fn getenvFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    const name = try stringArg(ev, args[0]);
    defer ev.allocator.free(name);
    const name_z = try ev.allocator.dupeSentinel(u8, name, 0);
    defer ev.allocator.free(name_z);
    const found = std.c.getenv(name_z) orelse return value.NIL;
    return ev.heap.allocString(std.mem.span(found));
}

/// `(%sha256-hex string)` is the SHA-256 of the UTF-8 of `string`, as
/// 64 lowercase hexadecimal digits.
fn sha256HexFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    const bytes = try stringArg(ev, args[0]);
    defer ev.allocator.free(bytes);
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    return ev.heap.allocString(&hex);
}

fn printerSourceFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 0) return Error.WrongArgCount;
    return ev.heap.allocString(printer_source);
}
