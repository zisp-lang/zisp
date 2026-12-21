//! Lines typed and edited at a terminal, read back as console input.

const std = @import("std");
const testing = std.testing;
const zisp = @import("zisp");
const LineEditor = zisp.line_editor.LineEditor;
const PseudoTerminal = @import("../pseudo_terminal.zig").PseudoTerminal;

const LEFT = "\x1b[D";
const RIGHT = "\x1b[C";
const UP = "\x1b[A";
const DOWN = "\x1b[B";
const DELETE = "\x1b[3~";
const BACKSPACE = "\x7f";

/// A line editor reading keys typed at a pseudo-terminal, echoing to
/// `echoed`.
const Session = struct {
    terminal: PseudoTerminal,
    echoed: std.Io.Writer.Allocating,
    buffer: [256]u8 = undefined,
    editor: LineEditor = undefined,

    fn start(self: *Session) !void {
        self.terminal = try PseudoTerminal.open();
        try self.terminal.passKeys();
        self.echoed = .init(testing.allocator);
        self.editor = .init(testing.allocator, self.terminal.terminal, &self.echoed.writer, &self.buffer);
    }

    fn finish(self: *Session) void {
        self.editor.deinit();
        self.echoed.deinit();
        self.terminal.close();
    }

    fn line(self: *Session) ![]u8 {
        return self.editor.interface.takeDelimiterInclusive('\n');
    }
};

/// The line read after typing `keys`.
fn expectLine(expected: []const u8, keys: []const u8) !void {
    var session: Session = .{ .terminal = undefined, .echoed = undefined };
    try session.start();
    defer session.finish();
    try session.terminal.send(keys);
    try testing.expectEqualStrings(expected, try session.line());
}

/// The lines read, one per entry of `expected`, after typing `keys`.
fn expectLines(expected: []const []const u8, keys: []const u8) !void {
    var session: Session = .{ .terminal = undefined, .echoed = undefined };
    try session.start();
    defer session.finish();
    try session.terminal.send(keys);
    for (expected) |text| try testing.expectEqualStrings(text, try session.line());
}

test "typed text ending with return is read as a line" {
    try expectLine("(+ 1 2)\n", "(+ 1 2)\r");
}

test "typed text ending with a newline is read as a line" {
    try expectLine("(+ 1 2)\n", "(+ 1 2)\n");
}

test "text typed after the left arrow is inserted before the cursor" {
    try expectLine("(list 1 2)\n", "(list 2)" ++ LEFT ++ LEFT ++ "1 \r");
}

test "the right arrow moves the cursor forward and stops at the end of the line" {
    try expectLine("abc\n", "ac" ++ LEFT ++ LEFT ++ RIGHT ++ "b" ++ RIGHT ++ RIGHT ++ "\r");
}

test "control-b and control-f move the cursor back and forward" {
    try expectLine("abc\n", "bc\x02\x02a\x06\x06\x06\x06\r");
}

test "backspace deletes the character before the cursor and does nothing at the start" {
    try expectLine("ac\n", "abc" ++ LEFT ++ BACKSPACE ++ "\x01" ++ BACKSPACE ++ "\r");
}

test "control-h deletes the character before the cursor" {
    try expectLine("ab\n", "abc\x08\r");
}

test "the delete key deletes the character under the cursor and does nothing at the end" {
    try expectLine("ac\n", "abc" ++ LEFT ++ LEFT ++ DELETE ++ "\x05" ++ DELETE ++ "\r");
}

test "control-d deletes the character under the cursor on a line with text" {
    try expectLine("bc\n", "abc\x01\x04\r");
}

test "control-a and control-e move to the start and the end of the line" {
    try expectLine("(ab)\n", "ab\x01(\x05)\r");
}

test "the home and end keys move to the start and the end of the line" {
    try expectLines(
        &.{ "(a)\n", "(b)\n", "(c)\n", "(d)\n" },
        "a\x1b[H(\x1b[F)\r" ++ "b\x1b[1~(\x1b[4~)\r" ++ "c\x1b[7~(\x1b[8~)\r" ++ "d\x1bOH(\x1bOF)\r",
    );
}

test "control-k deletes from the cursor to the end of the line" {
    try expectLine("ab\n", "abcd" ++ LEFT ++ LEFT ++ "\x0b\r");
}

test "control-u deletes from the start of the line to the cursor" {
    try expectLine("cd\n", "abcd" ++ LEFT ++ LEFT ++ "\x15\r");
}

test "keys the editor has no use for are ignored" {
    try expectLine("abc\n", "a\x07b\x1bxc\x1b[5~\x1b[Z\r");
}

test "the up arrow recalls earlier lines and stops at the earliest" {
    try expectLines(&.{ "first\n", "second\n", "first\n" }, "first\rsecond\r" ++ UP ++ UP ++ UP ++ "\r");
}

test "the up arrow with no earlier lines leaves the line as typed" {
    try expectLine("typed\n", "typed" ++ UP ++ "\r");
}

test "the down arrow returns to later lines and then to the line being typed" {
    try expectLines(
        &.{ "first\n", "second\n", "second\n", "draft\n" },
        "first\rsecond\r" ++ UP ++ UP ++ DOWN ++ "\r" ++ "draft" ++ UP ++ DOWN ++ DOWN ++ "\r",
    );
}

test "control-p and control-n recall earlier and later lines" {
    try expectLines(&.{ "first\n", "second\n", "first\n" }, "first\rsecond\r\x10\x10\x0e\x10\r");
}

test "empty lines and a line repeating the one before are not recalled" {
    try expectLines(&.{ "one\n", "\n", "one\n", "two\n", "one\n" }, "one\r\rone\rtwo\r" ++ UP ++ UP ++ "\r");
}

test "the cursor moves over a character of several bytes as one" {
    try expectLine("x\u{e9}\n", "\u{e9}a" ++ LEFT ++ LEFT ++ "x" ++ RIGHT ++ RIGHT ++ BACKSPACE ++ "\r");
}

test "control-d on an empty line ends the input" {
    var session: Session = .{ .terminal = undefined, .echoed = undefined };
    try session.start();
    defer session.finish();
    try session.terminal.send("last\r\x04");
    try testing.expectEqualStrings("last\n", try session.line());
    try testing.expectError(error.EndOfStream, session.line());
    try testing.expectError(error.EndOfStream, session.line());
}

test "closing the terminal ends the input" {
    var session: Session = .{ .terminal = undefined, .echoed = undefined };
    try session.start();
    defer {
        session.editor.deinit();
        session.echoed.deinit();
        session.terminal.closeTerminal();
    }
    session.terminal.closeController();
    try testing.expectError(error.EndOfStream, session.line());
}

test "typed text is echoed with the cursor kept in place" {
    var session: Session = .{ .terminal = undefined, .echoed = undefined };
    try session.start();
    defer session.finish();
    try session.terminal.send("ab" ++ LEFT ++ "X\r");
    _ = try session.line();
    try testing.expectEqualStrings(
        "a\x1b[K" ++ "\x1b[1Dab\x1b[K" ++ "\x1b[2Dab\x1b[K\x1b[1D" ++ "\x1b[1DaXb\x1b[K\x1b[1D" ++ "\x1b[1C\n",
        session.echoed.written(),
    );
}

test "a line longer than the reader's buffer is read in parts" {
    const terminal = try PseudoTerminal.open();
    defer terminal.close();
    try terminal.passKeys();
    var echoed: std.Io.Writer.Allocating = .init(testing.allocator);
    defer echoed.deinit();
    var buffer: [8]u8 = undefined;
    var editor: LineEditor = .init(testing.allocator, terminal.terminal, &echoed.writer, &buffer);
    defer editor.deinit();
    try terminal.send("(+ 1 2 3 4)\r");
    try testing.expectError(error.StreamTooLong, editor.interface.takeDelimiterInclusive('\n'));
    try testing.expectEqualStrings("(+ 1 2 3", editor.interface.buffered());
    editor.interface.tossBuffered();
    try testing.expectEqualStrings(" 4)\n", try editor.interface.takeDelimiterInclusive('\n'));
}

test "edited lines stream to a writer until the input ends" {
    var session: Session = .{ .terminal = undefined, .echoed = undefined };
    try session.start();
    defer session.finish();
    try session.terminal.send("a\rb\r\x04");
    var lines: std.Io.Writer.Allocating = .init(testing.allocator);
    defer lines.deinit();
    _ = try session.editor.interface.streamRemaining(&lines.writer);
    try testing.expectEqualStrings("a\nb\n", lines.written());
}

test "input that is not a terminal cannot be read" {
    var pipe_ends: [2]std.c.fd_t = undefined;
    try testing.expectEqual(@as(c_int, 0), std.c.pipe(&pipe_ends));
    defer for (pipe_ends) |end| {
        _ = std.c.close(end);
    };
    var echoed: std.Io.Writer.Allocating = .init(testing.allocator);
    defer echoed.deinit();
    var buffer: [64]u8 = undefined;
    var editor: LineEditor = .init(testing.allocator, pipe_ends[0], &echoed.writer, &buffer);
    defer editor.deinit();
    try testing.expectError(error.ReadFailed, editor.interface.takeDelimiterInclusive('\n'));
}
