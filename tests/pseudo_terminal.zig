//! A pseudo-terminal for tests: keys are written to `controller`, and a
//! program reading `terminal` sees them as typed at a terminal.

const std = @import("std");
const c = std.c;

extern "c" fn posix_openpt(flags: c_int) c_int;
extern "c" fn grantpt(fd: c_int) c_int;
extern "c" fn unlockpt(fd: c_int) c_int;
extern "c" fn ptsname(fd: c_int) ?[*:0]const u8;

const open_flags: c.O = .{ .ACCMODE = .RDWR, .NOCTTY = true };

pub const PseudoTerminal = struct {
    controller: c.fd_t,
    terminal: c.fd_t,

    pub fn open() !PseudoTerminal {
        const controller = posix_openpt(@bitCast(open_flags));
        if (controller < 0) return error.NoPseudoTerminal;
        errdefer _ = c.close(controller);
        if (grantpt(controller) != 0 or unlockpt(controller) != 0) return error.NoPseudoTerminal;
        const name = ptsname(controller) orelse return error.NoPseudoTerminal;
        const terminal = c.open(name, open_flags);
        if (terminal < 0) return error.NoPseudoTerminal;
        return .{ .controller = controller, .terminal = terminal };
    }

    pub fn close(self: PseudoTerminal) void {
        self.closeController();
        self.closeTerminal();
    }

    pub fn closeController(self: PseudoTerminal) void {
        _ = c.close(self.controller);
    }

    pub fn closeTerminal(self: PseudoTerminal) void {
        _ = c.close(self.terminal);
    }

    /// Type `keys` at the terminal.
    pub fn send(self: PseudoTerminal, keys: []const u8) !void {
        var sent: usize = 0;
        while (sent < keys.len) {
            const count = c.write(self.controller, keys[sent..].ptr, keys.len - sent);
            if (count <= 0) return error.WriteFailed;
            sent += @intCast(count);
        }
    }

    /// Set the terminal to pass keys through one at a time, unechoed.
    pub fn passKeys(self: PseudoTerminal) !void {
        var settings: c.termios = undefined;
        if (c.tcgetattr(self.terminal, &settings) != 0) return error.NotATerminal;
        settings.lflag.ICANON = false;
        settings.lflag.ECHO = false;
        if (c.tcsetattr(self.terminal, .NOW, &settings) != 0) return error.NotATerminal;
    }

    /// Whether the program reading the terminal has it passing keys
    /// through one at a time.
    pub fn passingKeys(self: PseudoTerminal) !bool {
        var settings: c.termios = undefined;
        if (c.tcgetattr(self.controller, &settings) != 0) return error.NotATerminal;
        return !settings.lflag.ICANON;
    }

    /// Read what the program wrote to the terminal into `seen` until it
    /// contains `text`.
    pub fn readUntil(self: PseudoTerminal, allocator: std.mem.Allocator, seen: *std.ArrayList(u8), text: []const u8) !void {
        var chunk: [256]u8 = undefined;
        while (std.mem.indexOf(u8, seen.items, text) == null) {
            const count = c.read(self.controller, &chunk, chunk.len);
            if (count <= 0) return error.EndOfStream;
            try seen.appendSlice(allocator, chunk[0..@intCast(count)]);
        }
    }
};
