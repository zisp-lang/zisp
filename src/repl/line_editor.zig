//! Console input read from a terminal one edited line at a time. The
//! cursor moves with the arrow keys, Home, End, Ctrl-A and Ctrl-E, text is
//! inserted at the cursor, Backspace, Delete and Ctrl-D delete around it,
//! Ctrl-K and Ctrl-U delete to the end and to the start, and the up and
//! down arrows recall earlier lines. Ctrl-D on an empty line ends the
//! input.

const std = @import("std");
const c = std.c;
const Allocator = std.mem.Allocator;
const Reader = std.Io.Reader;
const Writer = std.Io.Writer;

const ESCAPE = 0x1b;
const BACKSPACE = 0x7f;
const CONTROL_H = 0x08;

pub const LineEditor = struct {
    allocator: Allocator,
    input: c.fd_t,
    /// Where typed text is echoed, the terminal's output.
    echo: *Writer,
    interface: Reader,
    line: std.ArrayList(u8) = .empty,
    /// Byte offset of the cursor in `line`.
    cursor: usize = 0,
    /// Columns the terminal's cursor sits right of where the line starts.
    shown_column: usize = 0,
    history: std.ArrayList([]u8) = .empty,
    /// The history entry being shown, or `history.len` for the line typed
    /// before any was recalled.
    recalled: usize = 0,
    draft: std.ArrayList(u8) = .empty,
    /// The accepted line and its newline, waiting to be read.
    accepted: std.ArrayList(u8) = .empty,
    accepted_read: usize = 0,
    at_end: bool = false,

    pub fn init(allocator: Allocator, input: c.fd_t, echo: *Writer, buffer: []u8) LineEditor {
        return .{
            .allocator = allocator,
            .input = input,
            .echo = echo,
            .interface = .{
                .vtable = &.{ .stream = stream, .readVec = readVec },
                .buffer = buffer,
                .seek = 0,
                .end = 0,
            },
        };
    }

    pub fn deinit(self: *LineEditor) void {
        for (self.history.items) |entry| self.allocator.free(entry);
        self.history.deinit(self.allocator);
        self.line.deinit(self.allocator);
        self.draft.deinit(self.allocator);
        self.accepted.deinit(self.allocator);
    }

    fn stream(r: *Reader, w: *Writer, limit: std.Io.Limit) Reader.StreamError!usize {
        const self: *LineEditor = @fieldParentPtr("interface", r);
        try self.awaitLine();
        const count = try w.write(limit.slice(self.accepted.items[self.accepted_read..]));
        self.accepted_read += count;
        return count;
    }

    fn readVec(r: *Reader, data: [][]u8) Reader.Error!usize {
        _ = data;
        try fillBuffer(@fieldParentPtr("interface", r));
        return 0;
    }

    /// Move the next part of the accepted line into the reader's buffer,
    /// editing a new line first when none is waiting.
    fn fillBuffer(self: *LineEditor) Reader.Error!void {
        try self.awaitLine();
        const r = &self.interface;
        if (r.seek > 0) {
            const kept = r.end - r.seek;
            @memmove(r.buffer[0..kept], r.buffer[r.seek..r.end]);
            r.seek = 0;
            r.end = kept;
        }
        const waiting = self.accepted.items[self.accepted_read..];
        const count = @min(waiting.len, r.buffer.len - r.end);
        @memcpy(r.buffer[r.end..][0..count], waiting[0..count]);
        r.end += count;
        self.accepted_read += count;
    }

    /// Edit a new line when none of the accepted one is left to read.
    fn awaitLine(self: *LineEditor) Reader.Error!void {
        if (self.accepted_read < self.accepted.items.len) return;
        if (self.at_end) return error.EndOfStream;
        self.editLine() catch |e| switch (e) {
            error.EndOfStream => {
                self.at_end = true;
                return error.EndOfStream;
            },
            else => return error.ReadFailed,
        };
    }

    const EditError = error{ EndOfStream, ReadFailed, WriteFailed, OutOfMemory };

    /// Read keys until a line is accepted, with the terminal set to pass
    /// each key through without echoing it.
    fn editLine(self: *LineEditor) EditError!void {
        var original: c.termios = undefined;
        if (c.tcgetattr(self.input, &original) != 0) return error.ReadFailed;
        var keys = original;
        keys.lflag.ICANON = false;
        keys.lflag.ECHO = false;
        keys.cc[@backingInt(c.V.MIN)] = 1;
        keys.cc[@backingInt(c.V.TIME)] = 0;
        _ = c.tcsetattr(self.input, .NOW, &keys);
        defer _ = c.tcsetattr(self.input, .NOW, &original);

        self.line.clearRetainingCapacity();
        self.cursor = 0;
        self.shown_column = 0;
        self.recalled = self.history.items.len;
        while (true) {
            const key = try self.readByte();
            switch (key) {
                '\r', '\n' => return self.accept(),
                ESCAPE => try self.escapeSequence(),
                BACKSPACE, CONTROL_H => try self.deleteBefore(),
                0x01 => try self.moveTo(0),
                0x05 => try self.moveTo(self.line.items.len),
                0x02 => try self.moveTo(self.previousBoundary()),
                0x06 => try self.moveTo(self.nextBoundary()),
                0x04 => {
                    if (self.line.items.len == 0) return error.EndOfStream;
                    try self.deleteAt();
                },
                0x0b => {
                    self.line.shrinkRetainingCapacity(self.cursor);
                    try self.redraw();
                },
                0x15 => {
                    try self.line.replaceRange(self.allocator, 0, self.cursor, "");
                    self.cursor = 0;
                    try self.redraw();
                },
                0x10 => try self.recall(.earlier),
                0x0e => try self.recall(.later),
                else => if (key >= ' ') try self.insert(key),
            }
        }
    }

    fn readByte(self: *LineEditor) EditError!u8 {
        var byte: [1]u8 = undefined;
        while (true) {
            const count = c.read(self.input, &byte, 1);
            if (count == 1) return byte[0];
            if (count == 0 or c.errno(count) != .INTR) return error.EndOfStream;
        }
    }

    /// Act on the key sent as `ESC [` or `ESC O`, its parameters, and a
    /// final letter or `~`.
    fn escapeSequence(self: *LineEditor) EditError!void {
        const introducer = try self.readByte();
        if (introducer != '[' and introducer != 'O') return;
        var parameter: usize = 0;
        var final = try self.readByte();
        while (final >= '0' and final <= '9') : (final = try self.readByte()) {
            parameter = parameter * 10 + (final - '0');
        }
        switch (final) {
            'A' => try self.recall(.earlier),
            'B' => try self.recall(.later),
            'C' => try self.moveTo(self.nextBoundary()),
            'D' => try self.moveTo(self.previousBoundary()),
            'H' => try self.moveTo(0),
            'F' => try self.moveTo(self.line.items.len),
            '~' => switch (parameter) {
                1, 7 => try self.moveTo(0),
                4, 8 => try self.moveTo(self.line.items.len),
                3 => try self.deleteAt(),
                else => {},
            },
            else => {},
        }
    }

    fn insert(self: *LineEditor, byte: u8) EditError!void {
        try self.line.insert(self.allocator, self.cursor, byte);
        self.cursor += 1;
        try self.redraw();
    }

    fn deleteBefore(self: *LineEditor) EditError!void {
        const start = self.previousBoundary();
        try self.line.replaceRange(self.allocator, start, self.cursor - start, "");
        self.cursor = start;
        try self.redraw();
    }

    fn deleteAt(self: *LineEditor) EditError!void {
        const stop = self.nextBoundary();
        try self.line.replaceRange(self.allocator, self.cursor, stop - self.cursor, "");
        try self.redraw();
    }

    fn moveTo(self: *LineEditor, offset: usize) EditError!void {
        self.cursor = offset;
        try self.redraw();
    }

    /// The byte offset of the character before the cursor.
    fn previousBoundary(self: *const LineEditor) usize {
        var offset = self.cursor;
        if (offset == 0) return 0;
        offset -= 1;
        while (offset > 0 and isContinuation(self.line.items[offset])) offset -= 1;
        return offset;
    }

    /// The byte offset of the character after the cursor.
    fn nextBoundary(self: *const LineEditor) usize {
        var offset = self.cursor;
        if (offset >= self.line.items.len) return offset;
        offset += 1;
        while (offset < self.line.items.len and isContinuation(self.line.items[offset])) offset += 1;
        return offset;
    }

    const Direction = enum { earlier, later };

    fn recall(self: *LineEditor, direction: Direction) EditError!void {
        const count = self.history.items.len;
        switch (direction) {
            .earlier => {
                if (self.recalled == 0) return;
                if (self.recalled == count) {
                    self.draft.clearRetainingCapacity();
                    try self.draft.appendSlice(self.allocator, self.line.items);
                }
                self.recalled -= 1;
            },
            .later => {
                if (self.recalled == count) return;
                self.recalled += 1;
            },
        }
        const shown = if (self.recalled == count) self.draft.items else self.history.items[self.recalled];
        self.line.clearRetainingCapacity();
        try self.line.appendSlice(self.allocator, shown);
        self.cursor = self.line.items.len;
        try self.redraw();
    }

    /// Show the line with the cursor in place, starting from the column
    /// the line began in.
    fn redraw(self: *LineEditor) EditError!void {
        if (self.shown_column > 0) try self.echo.print("\x1b[{d}D", .{self.shown_column});
        try self.echo.writeAll(self.line.items);
        try self.echo.writeAll("\x1b[K");
        const after = columns(self.line.items[self.cursor..]);
        if (after > 0) try self.echo.print("\x1b[{d}D", .{after});
        self.shown_column = columns(self.line.items[0..self.cursor]);
        try self.echo.flush();
    }

    fn accept(self: *LineEditor) EditError!void {
        const after = columns(self.line.items[self.cursor..]);
        if (after > 0) try self.echo.print("\x1b[{d}C", .{after});
        try self.echo.writeAll("\n");
        try self.echo.flush();
        const items = self.history.items;
        if (self.line.items.len > 0 and (items.len == 0 or !std.mem.eql(u8, items[items.len - 1], self.line.items))) {
            try self.history.append(self.allocator, try self.allocator.dupe(u8, self.line.items));
        }
        self.accepted.clearRetainingCapacity();
        try self.accepted.appendSlice(self.allocator, self.line.items);
        try self.accepted.append(self.allocator, '\n');
        self.accepted_read = 0;
    }
};

fn isContinuation(byte: u8) bool {
    return byte & 0xc0 == 0x80;
}

/// Columns `text` takes, one per character.
fn columns(text: []const u8) usize {
    var count: usize = 0;
    for (text) |byte| {
        if (!isContinuation(byte)) count += 1;
    }
    return count;
}
