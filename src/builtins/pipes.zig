//! The pipes and files a started program's standard input, output and
//! error are attached to, and waiting for and signaling the program.
//! Freestanding and WASI builds start no programs, so each call fails
//! there and the operating system code is never compiled in.

const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");

pub const available = !build_options.freestanding and builtin.os.tag != .wasi and builtin.os.tag != .freestanding;

pub const PipeError = error{FileError};

const c = std.c;

/// A pipe as its read end and its write end. Neither end is passed on to
/// a program started later.
pub fn open() PipeError![2]i32 {
    if (!available) return error.FileError;
    return std.Io.Threaded.pipe2(.{ .CLOEXEC = true }) catch error.FileError;
}

/// The file at `path`, opened for reading, or for writing with each write
/// added at its end and the file made when it is missing.
pub fn openFile(path: []const u8, writing: bool) PipeError!i32 {
    if (!available) return error.FileError;
    var buffer: [std.fs.max_path_bytes:0]u8 = undefined;
    if (path.len >= buffer.len) return error.FileError;
    @memcpy(buffer[0..path.len], path);
    buffer[path.len] = 0;
    const flags: std.posix.O = if (writing)
        .{ .ACCMODE = .WRONLY, .APPEND = true, .CREAT = true, .CLOEXEC = true }
    else
        .{ .ACCMODE = .RDONLY, .CLOEXEC = true };
    const fd = c.open(&buffer, flags, @as(c_uint, 0o666));
    if (fd < 0) return error.FileError;
    return fd;
}

pub const ConnectError = error{ HostNotFound, ConnectionFailed };

/// A TCP connection to `port` on `host`, a name or an address, trying
/// each address the name resolves to in turn.
pub fn connect(host: [:0]const u8, port: u16) ConnectError!i32 {
    if (!available) return error.ConnectionFailed;
    var service: [8]u8 = undefined;
    const port_text = std.fmt.bufPrintSentinel(&service, "{d}", .{port}, 0) catch unreachable;
    var hints = std.mem.zeroes(c.addrinfo);
    hints.family = c.AF.UNSPEC;
    hints.socktype = c.SOCK.STREAM;
    var found: ?*c.addrinfo = null;
    if (@backingInt(c.getaddrinfo(host, port_text, &hints, &found)) != 0) return error.HostNotFound;
    defer c.freeaddrinfo(found.?);
    var entry = found;
    while (entry) |address| : (entry = address.next) {
        const fd = c.socket(@intCast(address.family), @intCast(address.socktype), @intCast(address.protocol));
        if (fd < 0) continue;
        _ = c.fcntl(fd, c.F.SETFD, @as(c_int, c.FD_CLOEXEC));
        if (c.connect(fd, address.addr.?, address.addrlen) == 0) return fd;
        _ = c.close(fd);
    }
    return error.ConnectionFailed;
}

pub fn close(fd: i32) void {
    if (!available) return;
    _ = c.close(fd);
}

/// Read what `fd` has, waiting until there is something. Zero at its end.
pub fn readSome(fd: i32, buffer: []u8) PipeError!usize {
    if (!available) return error.FileError;
    return std.posix.read(fd, buffer) catch error.FileError;
}

/// Write all of `bytes` to `fd`, waiting while the pipe is full.
pub fn writeAll(fd: i32, bytes: []const u8) PipeError!void {
    if (!available) return error.FileError;
    var rest = bytes;
    while (rest.len > 0) {
        const written = c.write(fd, rest.ptr, rest.len);
        if (written < 0) {
            if (std.posix.errno(written) == .INTR) continue;
            return error.FileError;
        }
        rest = rest[@intCast(written)..];
    }
}

/// Whether reading `fd` would return at once.
pub fn ready(fd: i32) bool {
    if (!available) return false;
    var polled = [_]std.posix.pollfd{.{ .fd = fd, .events = std.posix.POLL.IN, .revents = 0 }};
    const count = std.posix.poll(&polled, 0) catch return false;
    return count > 0;
}

/// How a program ended, as `waitpid` reports it.
pub const Ending = union(enum) { running, exited: u8, signaled: u32 };

/// How the program `pid` has ended, waiting for it when `hang` is set.
pub fn wait(pid: i32, hang: bool) PipeError!Ending {
    if (!available) return error.FileError;
    var status: c_int = 0;
    while (true) {
        const found = c.waitpid(pid, &status, if (hang) 0 else c.W.NOHANG);
        if (found == 0) return .running;
        if (found < 0) {
            if (std.posix.errno(found) == .INTR) continue;
            return error.FileError;
        }
        break;
    }
    const bits: u32 = @bitCast(status);
    if (c.W.IFEXITED(bits)) return .{ .exited = c.W.EXITSTATUS(bits) };
    return .{ .signaled = @backingInt(c.W.TERMSIG(bits)) };
}

/// Send the signal numbered `signal` to the program `pid`. False when it
/// cannot be signaled.
pub fn kill(pid: i32, signal: u32) bool {
    if (!available) return false;
    return c.kill(pid, @fromBackingInt(@intCast(signal))) == 0;
}

/// Send `input` to `input_fd` while reading `output_fd` and `error_fd` to
/// their ends, closing each when it is done. A program writing more than
/// a pipe holds is read while it is fed, so neither side waits on the
/// other.
pub fn pump(
    allocator: std.mem.Allocator,
    input_fd: ?i32,
    input: []const u8,
    output_fd: ?i32,
    error_fd: ?i32,
    output: *std.ArrayList(u8),
    errors: *std.ArrayList(u8),
) (PipeError || error{OutOfMemory})!void {
    if (!available) return error.FileError;
    var fds = [3]?i32{ input_fd, output_fd, error_fd };
    defer for (fds) |open_fd| if (open_fd) |fd| close(fd);
    var rest = input;
    if (fds[0]) |fd| {
        if (rest.len == 0) {
            close(fd);
            fds[0] = null;
        } else {
            const flags = c.fcntl(fd, c.F.GETFL);
            _ = c.fcntl(fd, c.F.SETFL, flags | @as(c_int, @bitCast(std.posix.O{ .NONBLOCK = true })));
        }
    }
    var chunk: [16384]u8 = undefined;
    while (fds[0] != null or fds[1] != null or fds[2] != null) {
        var polled: [3]std.posix.pollfd = undefined;
        var which: [3]usize = undefined;
        var count: usize = 0;
        for (fds, 0..) |open_fd, index| {
            const fd = open_fd orelse continue;
            const events: i16 = if (index == 0) std.posix.POLL.OUT else std.posix.POLL.IN;
            polled[count] = .{ .fd = fd, .events = events, .revents = 0 };
            which[count] = index;
            count += 1;
        }
        _ = std.posix.poll(polled[0..count], -1) catch return error.FileError;
        for (polled[0..count], which[0..count]) |entry, index| {
            if (entry.revents == 0) continue;
            const fd = fds[index].?;
            if (index == 0) {
                const written = c.write(fd, rest.ptr, rest.len);
                if (written < 0) switch (std.posix.errno(written)) {
                    .INTR, .AGAIN => continue,
                    // The program closed its input before reading it all.
                    else => rest = rest[rest.len..],
                } else rest = rest[@intCast(written)..];
                if (rest.len == 0) {
                    close(fd);
                    fds[0] = null;
                }
                continue;
            }
            const got = try readSome(fd, &chunk);
            if (got == 0) {
                close(fd);
                fds[index] = null;
                continue;
            }
            try (if (index == 1) output else errors).appendSlice(allocator, chunk[0..got]);
        }
    }
}
