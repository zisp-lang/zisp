//! The zisp executable run as a process: what it reads from standard
//! input, what it writes to standard output and standard error, and the
//! code it exits with.

const std = @import("std");
const testing = std.testing;
const exe_path = @import("zisp_exe").path;

const Outcome = struct {
    stdout: []u8,
    stderr: []u8,
    code: u8,

    fn deinit(self: Outcome) void {
        testing.allocator.free(self.stdout);
        testing.allocator.free(self.stderr);
    }
};

/// Run `script` with `/bin/sh`, where `$0` is the zisp executable and `$1`
/// is `dir`, a directory for the files a test writes.
fn shell(script: []const u8, dir: []const u8) !Outcome {
    const result = try std.process.run(testing.allocator, testing.io, .{
        .argv = &.{ "/bin/sh", "-c", script, exe_path, dir },
    });
    return .{
        .stdout = result.stdout,
        .stderr = result.stderr,
        .code = switch (result.term) {
            .exited => |code| code,
            else => return error.TestUnexpectedResult,
        },
    };
}

fn run(script: []const u8) !Outcome {
    return shell(script, ".");
}

/// A temporary directory, named relative to the working directory the
/// tests run in.
fn tmpPath(tmp: *const std.testing.TmpDir, buf: []u8) ![]const u8 {
    return std.fmt.bufPrint(buf, ".zig-cache/tmp/{s}", .{tmp.sub_path});
}

test "posix-getenv reads a set environment variable and NIL for an unset one" {
    const outcome = try run("unset ZISP_UNSET_VARIABLE; ZISP_STOCK_FILE=/var/stock.txt \"$0\" -q --batch --eval '(list (ext:posix-getenv \"ZISP_STOCK_FILE\") (ext:posix-getenv \"ZISP_UNSET_VARIABLE\"))'");
    defer outcome.deinit();
    try testing.expectEqualStrings("(\"/var/stock.txt\" NIL)\n", outcome.stdout);
}

test "an uncaught error prints its condition's report and exits with 1" {
    const outcome = try run("\"$0\" -q --batch --eval '(error \"Stock file is empty.\")'");
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp: error: Stock file is empty.\n", outcome.stderr);
    try testing.expectEqual(@as(u8, 1), outcome.code);
}

test "an uncaught error from inside the implementation prints its report" {
    const outcome = try run("\"$0\" -q --batch --eval '(car 5)'");
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp: error: 5 is not of type LIST.\n", outcome.stderr);
}

test "a failure inside the debugger hook is reported once and exits with 1" {
    const outcome = try run("\"$0\" -q --batch --eval '(defun step-one (x) (car x))' --eval '(let ((*debugger-hook* (lambda (condition hook) (declare (ignore condition hook)) (car 6)))) (step-one 5))'");
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp: error: 6 is not of type LIST.\n", outcome.stderr);
    try testing.expectEqual(@as(u8, 1), outcome.code);
}

test "the debugger commands run after an error two calls deep, and :abort returns to the top-level prompt" {
    const outcome = try run("\"$0\" -q < tests/lisp/debugger-commands.lisp");
    defer outcome.deinit();
    try testing.expectEqualStrings(@embedFile("lisp/debugger-commands.expected"), outcome.stdout);
}

test "step stops before each call for :step, :next, :out and :continue and shows each value" {
    const outcome = try run("\"$0\" -q < tests/lisp/step-session.lisp");
    defer outcome.deinit();
    try testing.expectEqualStrings(@embedFile("lisp/step-session.expected"), outcome.stdout);
}

test "the end of the input at the Step> prompt runs the form to the end" {
    const outcome = try run("printf '%s\\n' '(step (+ 1 2))' | \"$0\" -q");
    defer outcome.deinit();
    try testing.expectEqualStrings("* (+ 1 2)\nStep> 3\n* \n", outcome.stdout);
}

test "inspect shows the parts of a list, a structure, an instance and a hash table, selects a part and goes back" {
    const outcome = try run("\"$0\" -q < tests/lisp/inspect-session.lisp | sed 's/{[0-9A-F]*}/{address}/g'");
    defer outcome.deinit();
    try testing.expectEqualStrings(@embedFile("lisp/inspect-session.expected"), outcome.stdout);
}

test "the end of the input at the Inspect> prompt returns from inspect" {
    const outcome = try run("printf '%s\\n' '(inspect 7)' | \"$0\" -q");
    defer outcome.deinit();
    try testing.expectEqualStrings("* 7 is of type (INTEGER 0 1152921504606846975).\nInspect> NIL\n* \n", outcome.stdout);
}

test "load from --eval reports a file error naming the file" {
    const outcome = try run("\"$0\" -q --batch --eval '(load \"nothing.lisp\")'");
    defer outcome.deinit();
    try testing.expect(std.mem.startsWith(u8, outcome.stderr, "zisp: error: File error on "));
    try testing.expect(std.mem.endsWith(u8, outcome.stderr, "nothing.lisp.\n"));
}

test "--load of a missing file reports a file error naming the file" {
    const outcome = try run("\"$0\" -q --batch --load nothing.lisp");
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp: error: File error on nothing.lisp.\n", outcome.stderr);
    try testing.expectEqual(@as(u8, 1), outcome.code);
}

test "a random state seeded with t draws differently in each process" {
    const script = "\"$0\" -q --batch --eval '(princ (random 1000000000 (make-random-state t)))'";
    const first = try run(script);
    defer first.deinit();
    const second = try run(script);
    defer second.deinit();
    try testing.expect(first.stdout.len > 0);
    try testing.expect(!std.mem.eql(u8, first.stdout, second.stdout));
}

test "the REPL exits with the code quit was given" {
    const outcome = try run("printf '(quit 3)\\n' | \"$0\"");
    defer outcome.deinit();
    try testing.expectEqual(@as(u8, 3), outcome.code);
}

test "the REPL started with -q exits with the code quit was given" {
    const outcome = try run("printf '(quit 3)\\n' | \"$0\" -q");
    defer outcome.deinit();
    try testing.expectEqual(@as(u8, 3), outcome.code);
}

test "the REPL prints a prompt before each read" {
    const outcome = try run("printf '(+ 1 2)\\n(list 1\\n 2)\\n' | \"$0\"");
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp 0.0.1\n* 3\n* (1 2)\n* \n", outcome.stdout);
}

test "--version prints the version from build.zig.zon and exits with 0" {
    const outcome = try run("\"$0\" --version");
    defer outcome.deinit();
    const expected = try std.fmt.allocPrint(testing.allocator, "zisp {s}\n", .{@import("build_options").version});
    defer testing.allocator.free(expected);
    try testing.expectEqualStrings(expected, outcome.stdout);
    try testing.expectEqual(@as(u8, 0), outcome.code);
}

test "--help prints the usage to standard output and exits with 0" {
    const outcome = try run("\"$0\" --help");
    defer outcome.deinit();
    try testing.expectEqualStrings(@import("cli").HELP_TEXT, outcome.stdout);
    try testing.expectEqual(@as(u8, 0), outcome.code);
}

test "the REPL evaluates a form once its line is entered, before more input comes" {
    var child = try std.process.spawn(testing.io, .{
        .argv = &.{exe_path},
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.kill(testing.io);
    try child.stdin.?.writeStreamingAll(testing.io, "(+ 40 2)\n");

    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(testing.allocator);
    var buf: [256]u8 = undefined;
    while (std.mem.indexOf(u8, seen.items, "42\n") == null) {
        const n = try child.stdout.?.readStreaming(testing.io, &.{&buf});
        try testing.expect(n > 0);
        try seen.appendSlice(testing.allocator, buf[0..n]);
    }

    try child.stdin.?.writeStreamingAll(testing.io, "(quit 5)\n");
    child.stdin.?.close(testing.io);
    child.stdin = null;
    const term = try child.wait(testing.io);
    try testing.expectEqual(@as(u8, 5), term.exited);
}

test "a script whose first line starts with #! runs as an executable" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "report.lisp",
        .data = "#!/usr/bin/env zisp\n(format t \"args: ~S~%\" *command-line-arguments*)\n(quit 2)\n",
    });
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);
    const outcome = try shell(
        "chmod +x \"$1/report.lisp\" && PATH=\"$(dirname \"$0\"):$PATH\" \"$1/report.lisp\" bolts nuts",
        dir,
    );
    defer outcome.deinit();
    try testing.expectEqualStrings("args: (\"bolts\" \"nuts\")\n", outcome.stdout);
    try testing.expectEqual(@as(u8, 2), outcome.code);
}

test "require loads ASDF, and load-system loads a system's files in the order their dependencies set" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);
    const outcome = try shell(
        "XDG_CACHE_HOME=\"$PWD/$1\" \"$0\" -q --batch --load tests/asdf/load-inventory.lisp",
        dir,
    );
    defer outcome.deinit();
    try testing.expectEqualStrings("((\"units\" \"prices\" \"totals\") 700)", outcome.stdout);
}

test "a script reads the lines piped to it from *standard-input*" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "count.lisp",
        .data = "(format t \"~D lines~%\" (loop for line = (read-line nil nil) while line count t))\n",
    });
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);
    const outcome = try shell("printf 'bolts\\nnuts\\nwashers\\n' | \"$0\" \"$1/count.lisp\"", dir);
    defer outcome.deinit();
    try testing.expectEqualStrings("3 lines\n", outcome.stdout);
}

test "read-line under --batch reads a line of standard input" {
    const outcome = try run("printf 'restock\\n' | \"$0\" -q --batch --eval '(read-line)'");
    defer outcome.deinit();
    try testing.expectEqualStrings("\"restock\"\n", outcome.stdout);
}

test "y-or-n-p reads its answer from piped standard input" {
    const outcome = try run("printf 'y\\n' | \"$0\" -q --batch --eval '(y-or-n-p \"Restock?\")'");
    defer outcome.deinit();
    try testing.expect(std.mem.endsWith(u8, outcome.stdout, "T\n"));
}

test "*error-output* writes to standard error" {
    const outcome = try run("\"$0\" -q --batch --eval '(format *error-output* \"low stock~%\")' </dev/null");
    defer outcome.deinit();
    try testing.expectEqualStrings("low stock\n", outcome.stderr);
    try testing.expectEqualStrings("NIL\n", outcome.stdout);
}

test "*standard-output* is a synonym stream for *terminal-io*" {
    const outcome = try run("\"$0\" -q --batch --eval '(synonym-stream-symbol *standard-output*)' </dev/null");
    defer outcome.deinit();
    try testing.expectEqualStrings("*TERMINAL-IO*\n", outcome.stdout);
}

/// Keeps every cons it makes until the heap runs out, then exits with 0
/// when `storage-condition` was what stopped it.
const keep_every_cons = "(quit (if (eq (handler-case (loop (push (cons 1 2) *kept*)) (storage-condition () (setq *kept* nil) :caught)) :caught) 0 9))";

test "a loop that keeps every cons under --heap-size 64MB signals storage-condition and stays under 128MB" {
    var child = try std.process.spawn(testing.io, .{
        .argv = &.{ exe_path, "-q", "--heap-size", "64MB", "--batch", "--eval", "(defvar *kept* nil)", "--eval", keep_every_cons },
        .stdout = .ignore,
        .stderr = .ignore,
        .request_resource_usage_statistics = true,
    });
    const term = try child.wait(testing.io);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, term);
    const peak = child.resource_usage_statistics.getMaxRss() orelse return error.TestUnexpectedResult;
    try testing.expect(peak < 128 * 1024 * 1024);
}

test "the heap that grows past --heap-size reports that it is exhausted and exits with 1" {
    const outcome = try run("\"$0\" -q --heap-size 64MB --batch --eval '(let ((kept nil)) (loop (push (cons 1 2) kept)))'");
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp: error: Heap exhausted.\n", outcome.stderr);
    try testing.expectEqual(@as(u8, 1), outcome.code);
}
