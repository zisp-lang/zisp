//! How much of the thread's stack evaluation may use before it signals
//! `storage-condition`, which it does rather than overflow the stack.

const std = @import("std");
const builtin = @import("builtin");

/// The stack a WebAssembly build links with. build.zig reads it from here.
pub const WASM_STACK_BYTES = 16 * 1024 * 1024;

/// The stack of the thread the command line and the test runner evaluate
/// on. Only the pages a deep recursion touches are ever used.
pub const EVALUATION_STACK_BYTES: usize = 256 * 1024 * 1024;

/// Kept back once the rest is spent, for the handlers and the debugger
/// that run on top of the deepest frame.
pub const RESERVE_BYTES: usize = 1024 * 1024;

/// Left untouched below the reserve, for the guard page and for native
/// code a handler calls that does not pass through the check.
const MARGIN_BYTES: usize = 64 * 1024;

/// The lowest address evaluation may reach on the thread whose stack
/// holds `here`.
pub fn floorFor(here: usize) usize {
    if (comptime builtin.cpu.arch.isWasm()) return here -| (WASM_STACK_BYTES - 2 * RESERVE_BYTES);
    if (comptime !builtin.link_libc) return here -| (EVALUATION_STACK_BYTES - 2 * RESERVE_BYTES);
    return threadStackBottom(here) + RESERVE_BYTES + MARGIN_BYTES;
}

extern "c" fn pthread_get_stackaddr_np(thread: std.c.pthread_t) [*]u8;
extern "c" fn pthread_get_stacksize_np(thread: std.c.pthread_t) usize;
extern "c" fn pthread_getattr_np(thread: std.c.pthread_t, attr: *std.c.pthread_attr_t) c_int;
extern "c" fn pthread_attr_getstack(attr: *const std.c.pthread_attr_t, addr: *?*anyopaque, size: *usize) c_int;

/// The lowest address of this thread's stack. Where the system will not
/// say, the stack is taken to be eight megabytes, of which `here` is near
/// the top.
fn threadStackBottom(here: usize) usize {
    const self = std.c.pthread_self();
    switch (builtin.os.tag) {
        .macos => return @intFromPtr(pthread_get_stackaddr_np(self)) - pthread_get_stacksize_np(self),
        .linux => {
            var attr: std.c.pthread_attr_t = undefined;
            if (pthread_getattr_np(self, &attr) != 0) return here -| 8 * 1024 * 1024;
            defer _ = std.c.pthread_attr_destroy(&attr);
            var addr: ?*anyopaque = null;
            var size: usize = 0;
            _ = pthread_attr_getstack(&attr, &addr, &size);
            return @intFromPtr(addr);
        },
        else => @compileError("zisp runs on Linux and macOS"),
    }
}
