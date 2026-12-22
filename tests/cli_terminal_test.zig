//! The zisp REPL run as a process on a pseudo-terminal, with its lines
//! typed and edited as keys.

const std = @import("std");
const testing = std.testing;
const exe_path = @import("zisp_exe").path;
const PseudoTerminal = @import("pseudo_terminal.zig").PseudoTerminal;

const LEFT = "\x1b[D";
const RIGHT = "\x1b[C";
const UP = "\x1b[A";
const DELETE = "\x1b[3~";
const BACKSPACE = "\x7f";
const HOME = "\x01";
const END_OF_INPUT = "\x04";

/// Wait for the REPL to start reading keys, so what is typed next reaches
/// the line editor and not the terminal's own line buffer.
fn waitForKeys(terminal: PseudoTerminal) !void {
    var tries: usize = 0;
    while (!try terminal.passingKeys()) : (tries += 1) {
        if (tries == 10_000) return error.TestUnexpectedResult;
        try testing.io.sleep(.fromMilliseconds(1), .awake);
    }
}

test "the REPL on a terminal evaluates lines edited with the arrow keys and recalled with up" {
    const terminal = try PseudoTerminal.open();
    defer terminal.closeController();
    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(testing.allocator);
    var child = try startRepl(terminal, &seen);

    try terminal.send("(+ 1 3)" ++ LEFT ++ LEFT ++ BACKSPACE ++ " 20 \r");
    try terminal.readUntil(testing.allocator, &seen, "\r\n24\r\n* ");

    try waitForKeys(terminal);
    try terminal.send(UP ++ HOME ++ RIGHT ++ DELETE ++ "*\r");
    try terminal.readUntil(testing.allocator, &seen, "\r\n60\r\n* ");

    try waitForKeys(terminal);
    try terminal.send(END_OF_INPUT);
    const term = try child.wait(testing.io);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, term);
}

/// Start the REPL on `terminal`, and wait until it reads keys.
fn startRepl(terminal: PseudoTerminal, seen: *std.ArrayList(u8)) !std.process.Child {
    const handle: std.Io.File = .{ .handle = terminal.terminal, .flags = .{ .nonblocking = false } };
    const child = try std.process.spawn(testing.io, .{
        .argv = &.{ exe_path, "-q" },
        .stdin = .{ .file = handle },
        .stdout = .{ .file = handle },
        .stderr = .{ .file = handle },
    });
    terminal.closeTerminal();
    try terminal.readUntil(testing.allocator, seen, "* ");
    try waitForKeys(terminal);
    return child;
}

fn interrupt(child: std.process.Child) !void {
    if (std.c.kill(child.id.?, .INT) != 0) return error.TestUnexpectedResult;
}

test "SIGINT stops a running form and the top-level restart returns to the REPL" {
    const terminal = try PseudoTerminal.open();
    defer terminal.closeController();
    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(testing.allocator);
    var child = try startRepl(terminal, &seen);

    try terminal.send("(progn (print :started) (finish-output) (loop))\r");
    try terminal.readUntil(testing.allocator, &seen, ":STARTED");
    try interrupt(child);
    try terminal.readUntil(testing.allocator, &seen, ";; Debugger entered on INTERACTIVE-INTERRUPT:");
    try terminal.readUntil(testing.allocator, &seen, "Debug> ");

    try terminal.send(":abort\r");
    try terminal.readUntil(testing.allocator, &seen, ";; Aborted.\r\n* ");
    try waitForKeys(terminal);
    try terminal.send("(+ 1 2)\r");
    try terminal.readUntil(testing.allocator, &seen, "\r\n3\r\n* ");

    try waitForKeys(terminal);
    try terminal.send(END_OF_INPUT);
    const term = try child.wait(testing.io);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, term);
}

test "SIGINT stops a compiled loop and the continue restart resumes it" {
    const terminal = try PseudoTerminal.open();
    defer terminal.closeController();
    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(testing.allocator);
    var child = try startRepl(terminal, &seen);

    try terminal.send("(defvar *done* nil)\r");
    try terminal.readUntil(testing.allocator, &seen, "*DONE*\r\n* ");
    try waitForKeys(terminal);
    try terminal.send("(funcall (compile nil '(lambda () (print :started) (finish-output) (loop until *done*) :resumed)))\r");
    try terminal.readUntil(testing.allocator, &seen, ":STARTED");
    try interrupt(child);
    try terminal.readUntil(testing.allocator, &seen, "Debug> ");

    try terminal.send("(setq *done* t)\r");
    try terminal.readUntil(testing.allocator, &seen, "Debug> ");
    try terminal.send(":continue\r");
    try terminal.readUntil(testing.allocator, &seen, ":RESUMED\r\n* ");

    try waitForKeys(terminal);
    try terminal.send(END_OF_INPUT);
    const term = try child.wait(testing.io);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, term);
}
