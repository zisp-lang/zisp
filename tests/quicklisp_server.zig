//! An HTTP server on 127.0.0.1 that answers GET requests with fixed
//! bodies, and the tar and gzip files a Quicklisp install downloads,
//! built from the copies in vendor/.

const std = @import("std");
const c = std.c;

pub const Route = struct { path: []const u8, body: []const u8 };

pub const Server = struct {
    fd: i32,
    port: u16,
    routes: []const Route,
    stopping: std.atomic.Value(bool) = .init(false),
    thread: ?std.Thread = null,

    /// A server listening on a port the system picks, before it answers
    /// anything.
    pub fn listen() !Server {
        const fd = c.socket(c.AF.INET, c.SOCK.STREAM, 0);
        if (fd < 0) return error.SocketFailed;
        errdefer _ = c.close(fd);
        var address: c.sockaddr.in = .{ .port = 0, .addr = std.mem.nativeToBig(u32, 0x7f000001) };
        if (c.bind(fd, @ptrCast(&address), @sizeOf(c.sockaddr.in)) != 0) return error.BindFailed;
        if (c.listen(fd, 16) != 0) return error.ListenFailed;
        var length: c.socklen_t = @sizeOf(c.sockaddr.in);
        if (c.getsockname(fd, @ptrCast(&address), &length) != 0) return error.BindFailed;
        return .{ .fd = fd, .port = std.mem.bigToNative(u16, address.port), .routes = &.{} };
    }

    /// Answer requests on a thread of its own until `stop`.
    pub fn start(self: *Server, routes: []const Route) !void {
        self.routes = routes;
        self.thread = try std.Thread.spawn(.{}, serve, .{self});
    }

    pub fn stop(self: *Server) void {
        self.stopping.store(true, .release);
        // A connection of its own wakes the thread waiting in accept.
        const wake = c.socket(c.AF.INET, c.SOCK.STREAM, 0);
        if (wake >= 0) {
            var address: c.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, self.port), .addr = std.mem.nativeToBig(u32, 0x7f000001) };
            _ = c.connect(wake, @ptrCast(&address), @sizeOf(c.sockaddr.in));
            _ = c.close(wake);
        }
        if (self.thread) |thread| thread.join();
        _ = c.close(self.fd);
    }

    fn serve(self: *Server) void {
        while (true) {
            const connection = c.accept(self.fd, null, null);
            if (self.stopping.load(.acquire)) {
                if (connection >= 0) _ = c.close(connection);
                return;
            }
            if (connection < 0) continue;
            self.answer(connection);
            _ = c.close(connection);
        }
    }

    fn answer(self: *Server, connection: i32) void {
        var request: [8192]u8 = undefined;
        var length: usize = 0;
        while (std.mem.indexOf(u8, request[0..length], "\r\n\r\n") == null and length < request.len) {
            const got = c.read(connection, request[length..].ptr, request.len - length);
            if (got <= 0) return;
            length += @intCast(got);
        }
        var words = std.mem.tokenizeScalar(u8, request[0..length], ' ');
        _ = words.next();
        const target = words.next() orelse return;
        const body = for (self.routes) |route| {
            if (std.mem.eql(u8, route.path, target)) break route.body;
        } else null;
        var head: [128]u8 = undefined;
        const status = if (body == null) "404 Not Found" else "200 OK";
        const content = body orelse "";
        const header = std.fmt.bufPrint(&head, "HTTP/1.1 {s}\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n", .{ status, content.len }) catch return;
        writeAll(connection, header);
        writeAll(connection, content);
    }
};

fn writeAll(fd: i32, bytes: []const u8) void {
    var rest = bytes;
    while (rest.len > 0) {
        const written = c.write(fd, rest.ptr, rest.len);
        if (written <= 0) return;
        rest = rest[@intCast(written)..];
    }
}

/// A ustar archive of the files under `directory`, each named `prefix`
/// followed by its path there, in sorted order.
pub fn tarDirectory(allocator: std.mem.Allocator, io: std.Io, directory: []const u8, prefix: []const u8) ![]u8 {
    var dir = try std.Io.Dir.cwd().openDir(io, directory, .{ .iterate = true });
    defer dir.close(io);
    var paths: std.ArrayList([]const u8) = .empty;
    defer {
        for (paths.items) |path| allocator.free(path);
        paths.deinit(allocator);
    }
    var walker = try dir.walk(allocator);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        if (entry.kind == .file) try paths.append(allocator, try allocator.dupe(u8, entry.path));
    }
    std.mem.sort([]const u8, paths.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lessThan);

    var archive: std.ArrayList(u8) = .empty;
    errdefer archive.deinit(allocator);
    for (paths.items) |path| {
        const contents = try dir.readFileAlloc(io, path, allocator, .unlimited);
        defer allocator.free(contents);
        const name = try std.fmt.allocPrint(allocator, "{s}{s}", .{ prefix, path });
        defer allocator.free(name);
        try archive.appendSlice(allocator, &tarHeader(name, contents.len));
        try archive.appendSlice(allocator, contents);
        try archive.appendNTimes(allocator, 0, (512 - contents.len % 512) % 512);
    }
    try archive.appendNTimes(allocator, 0, 1024);
    return archive.toOwnedSlice(allocator);
}

fn tarHeader(name: []const u8, size: usize) [512]u8 {
    var header: [512]u8 = @splat(0);
    std.debug.assert(name.len < 100);
    @memcpy(header[0..name.len], name);
    @memcpy(header[100..107], "0000644");
    @memcpy(header[108..115], "0000000");
    @memcpy(header[116..123], "0000000");
    _ = std.fmt.bufPrint(header[124..135], "{o:0>11}", .{size}) catch unreachable;
    @memcpy(header[136..147], "00000000000");
    header[156] = '0';
    @memcpy(header[257..263], "ustar\x00");
    @memcpy(header[263..265], "00");
    @memset(header[148..156], ' ');
    var sum: u32 = 0;
    for (header) |byte| sum += byte;
    _ = std.fmt.bufPrint(header[148..155], "{o:0>6}\x00", .{sum}) catch unreachable;
    return header;
}

/// `bytes` compressed in the gzip format.
pub fn gzip(allocator: std.mem.Allocator, bytes: []const u8) ![]u8 {
    var out: std.Io.Writer.Allocating = try .initCapacity(allocator, 64 * 1024);
    errdefer out.deinit();
    const window = try allocator.alloc(u8, std.compress.flate.max_window_len);
    defer allocator.free(window);
    var compress = try std.compress.flate.Compress.init(&out.writer, window, .gzip, .default);
    try compress.writer.writeAll(bytes);
    try compress.finish();
    return out.toOwnedSlice();
}
