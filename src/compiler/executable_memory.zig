//! Memory that machine code is copied into and run from.

const std = @import("std");
const builtin = @import("builtin");

/// Whether `load` can make executable memory on this target.
pub const supported = switch (builtin.os.tag) {
    .macos => builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .x86_64,
    .linux => builtin.cpu.arch == .x86_64,
    else => false,
};

pub const Error = std.posix.MMapError || error{Unsupported};

/// A mapping holding machine code, readable and executable.
pub const Region = struct {
    bytes: []align(std.heap.page_size_min) u8,

    pub fn unmap(self: Region) void {
        std.posix.munmap(self.bytes);
    }
};

/// Map memory, copy `code` into it, and make it executable.
pub const load = if (!supported) loadUnsupported else if (builtin.cpu.arch == .aarch64) loadDarwin else loadThenProtect;

fn loadUnsupported(code: []const u8) Error!Region {
    _ = code;
    return error.Unsupported;
}

extern "c" fn pthread_jit_write_protect_np(enabled: c_int) void;
extern "c" fn sys_icache_invalidate(start: *anyopaque, len: usize) void;

// A MAP_JIT mapping is writable or executable for each thread in turn,
// as pthread_jit_write_protect_np sets it, and the instruction cache
// has to be told of the new code.
fn loadDarwin(code: []const u8) Error!Region {
    const bytes = try std.posix.mmap(null, code.len, .{ .READ = true, .WRITE = true, .EXEC = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .JIT = true }, -1, 0);
    pthread_jit_write_protect_np(0);
    @memcpy(bytes[0..code.len], code);
    pthread_jit_write_protect_np(1);
    sys_icache_invalidate(bytes.ptr, bytes.len);
    return .{ .bytes = bytes };
}

fn loadThenProtect(code: []const u8) Error!Region {
    const bytes = try std.posix.mmap(null, code.len, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    @memcpy(bytes[0..code.len], code);
    if (builtin.os.tag == .linux) {
        const rc = std.os.linux.mprotect(bytes.ptr, bytes.len, .{ .READ = true, .EXEC = true });
        std.debug.assert(std.os.linux.errno(rc) == .SUCCESS);
    } else {
        std.debug.assert(std.c.mprotect(bytes.ptr, bytes.len, .{ .READ = true, .EXEC = true }) == 0);
    }
    return .{ .bytes = bytes };
}
