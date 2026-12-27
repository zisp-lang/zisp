//! Ctrl-C at the terminal. The signal handler only records the request.
//! The evaluator takes it at the next form it evaluates or the next
//! backward jump it makes, where it is safe to run the debugger.

const std = @import("std");

/// A whole machine word, so machine code can test it with one load.
var requested: std.atomic.Value(usize) = .init(0);

/// The address of the word that is nonzero while an interrupt waits.
pub fn flagAddress() usize {
    return @intFromPtr(&requested.raw);
}

/// Ask the running form to stop and enter the debugger.
pub fn request() void {
    requested.store(1, .release);
}

/// Whether an interrupt is waiting to be taken.
pub fn pending() bool {
    return requested.load(.monotonic) != 0;
}

/// Take a waiting interrupt. False when there is none.
pub fn take() bool {
    return requested.swap(0, .acquire) != 0;
}

/// Drop a waiting interrupt.
pub fn discard() void {
    requested.store(0, .release);
}

fn onInterruptSignal(_: std.posix.SIG) callconv(.c) void {
    request();
}

/// Make SIGINT request an interrupt instead of ending the process.
/// Returns the action it replaced.
pub fn catchInterruptSignal() std.posix.Sigaction {
    const action: std.posix.Sigaction = .{
        .handler = .{ .handler = onInterruptSignal },
        .mask = std.posix.sigemptyset(),
        .flags = std.posix.SA.RESTART,
    };
    var previous: std.posix.Sigaction = undefined;
    std.posix.sigaction(.INT, &action, &previous);
    return previous;
}

/// Put back the SIGINT action `catchInterruptSignal` replaced.
pub fn restoreInterruptSignal(previous: std.posix.Sigaction) void {
    std.posix.sigaction(.INT, &previous, null);
}
