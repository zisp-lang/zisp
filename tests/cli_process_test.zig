//! The zisp executable run as a process: what it reads from standard
//! input, what it writes to standard output and standard error, and the
//! code it exits with.

const std = @import("std");
const testing = std.testing;
const exe_path = @import("zisp_exe").path;
const quicklisp_server = @import("quicklisp_server.zig");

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

test "the arguments after -- are the command-line arguments an --eval reads" {
    const outcome = try run("\"$0\" --batch -e '(print ext:*command-line-arguments*)' -- a b");
    defer outcome.deinit();
    try testing.expectEqualStrings("\n(\"a\" \"b\") (\"a\" \"b\")\n", outcome.stdout);
}

test "the command-line arguments are NIL when nothing follows --" {
    const outcome = try run("\"$0\" --batch -e '(print ext:*command-line-arguments*)' --");
    defer outcome.deinit();
    try testing.expectEqualStrings("\nNIL NIL\n", outcome.stdout);
}

test "universal time decodes to local time in the TZ zone, with daylight saving in summer" {
    const outcome = try run("TZ=CST6CDT,M3.2.0,M11.1.0 \"$0\" -q --batch" ++
        " -e '(multiple-value-list (decode-universal-time (encode-universal-time 0 0 18 15 12 2026 0)))'" ++
        " -e '(multiple-value-list (decode-universal-time (encode-universal-time 0 30 19 4 7 2026 0)))'" ++
        " -e '(= (encode-universal-time 0 30 14 4 7 2026) (encode-universal-time 0 30 19 4 7 2026 0))'" ++
        " -e '(= (encode-universal-time 0 0 12 15 12 2026) (encode-universal-time 0 0 18 15 12 2026 0))'");
    defer outcome.deinit();
    try testing.expectEqualStrings(
        "(0 0 12 15 12 2026 1 NIL 6)\n(0 30 14 4 7 2026 5 T 6)\nT\nT\n",
        outcome.stdout,
    );
}

test "get-decoded-time gives the hour date shows and zone 6 in Chicago, and zone 0 in UTC" {
    const outcome = try run("h1=$(TZ=CST6CDT,M3.2.0,M11.1.0 date +%-H)" ++
        "; chicago=$(TZ=CST6CDT,M3.2.0,M11.1.0 \"$0\" -q --batch -e '(multiple-value-bind (s m h) (get-decoded-time) (declare (ignore s m)) (format nil \"~D ~A\" h (nth-value 8 (get-decoded-time))))')" ++
        "; h2=$(TZ=CST6CDT,M3.2.0,M11.1.0 date +%-H)" ++
        "; case \"$chicago\" in \"\\\"$h1 6\\\"\"|\"\\\"$h2 6\\\"\") echo chicago ok;; *) echo \"$h1 $h2 $chicago\";; esac" ++
        "; TZ=UTC \"$0\" -q --batch -e '(multiple-value-bind (s m h d mo y dow daylight zone) (get-decoded-time) (declare (ignore s m h d mo y dow)) (list daylight zone))'");
    defer outcome.deinit();
    try testing.expectEqualStrings("chicago ok\n(NIL 0)\n", outcome.stdout);
}

test "a time the system cannot convert to local time decodes as UTC" {
    const outcome = try run("TZ=CST6CDT,M3.2.0,M11.1.0 \"$0\" -q --batch" ++
        " -e '(nth-value 8 (decode-universal-time (expt 10 17)))'" ++
        " -e '(nth-value 8 (decode-universal-time (expt 10 30)))'" ++
        " -e '(handler-case (common-lisp::%local-time-offset \"now\") (type-error () :type-error))'" ++
        " -e '(handler-case (common-lisp::%local-time-offset) (program-error () :program-error))'");
    defer outcome.deinit();
    try testing.expectEqualStrings("0\n0\n:TYPE-ERROR\n:PROGRAM-ERROR\n", outcome.stdout);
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

test "an uncaught error in a script prints the form's file and line and a backtrace after its report" {
    const outcome = try run("\"$0\" tests/lisp/uncaught-error-script.lisp");
    defer outcome.deinit();
    try testing.expectEqualStrings(
        "zisp: error: 5 is not of type LIST.\n" ++
            "zisp: in the form at tests/lisp/uncaught-error-script.lisp:4\n" ++
            ";; Backtrace:\n" ++
            ";;   0: (INNER 5) at tests/lisp/uncaught-error-script.lisp:2:22\n" ++
            ";;   1: (OUTER 5) at tests/lisp/uncaught-error-script.lisp:4:1\n",
        outcome.stderr,
    );
    try testing.expectEqual(@as(u8, 1), outcome.code);
}

test "a reader error in a script names the file stream and what was wrong" {
    const outcome = try run("\"$0\" tests/lisp/reader-error-script.lisp");
    defer outcome.deinit();
    try testing.expectEqualStrings("\n1 ", outcome.stdout);
    try testing.expect(std.mem.startsWith(u8, outcome.stderr, "zisp: error: Reader error on the stream #<FILE-STREAM \""));
    try testing.expect(std.mem.indexOf(u8, outcome.stderr, "/tests/lisp/reader-error-script.lisp\" {") != null);
    try testing.expect(std.mem.endsWith(u8, outcome.stderr, "}>: No reader macro is defined for #z.\n"));
    try testing.expectEqual(@as(u8, 1), outcome.code);
}

test "an error a cleanup dropped is not reported for a later failure to read the script" {
    const outcome = try run("\"$0\" tests/lisp/dropped-error-script.lisp");
    defer outcome.deinit();
    try testing.expect(std.mem.startsWith(u8, outcome.stderr, "zisp: error: End of file"));
    try testing.expect(std.mem.indexOf(u8, outcome.stderr, "INNER") == null);
    try testing.expectEqual(@as(u8, 1), outcome.code);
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

test "the end of the input at the Debug> prompt aborts once and the REPL exits" {
    const outcome = try run("printf 'q\\n' | \"$0\" -q");
    defer outcome.deinit();
    try testing.expectEqualStrings(
        "* ;; Debugger entered on UNBOUND-VARIABLE:\n" ++
            ";;   The variable Q is unbound.\n" ++
            ";; Restarts:\n" ++
            ";;   0: [USE-VALUE] Use a value in place of Q.\n" ++
            ";;   1: [STORE-VALUE] Set the value of Q.\n" ++
            ";;   2: [ABORT] Return to the top level.\n" ++
            "Debug> ;; Aborted.\n* \n",
        outcome.stdout,
    );
    try testing.expectEqual(@as(u8, 0), outcome.code);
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

/// Run `script` with `$0` the zisp executable and `$1` a temporary
/// directory, after saving there `report`, an executable whose toplevel
/// function is `toplevel`, defined by `definition`.
fn withExecutable(definition: []const u8, toplevel: []const u8, script: []const u8) !Outcome {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);
    const full = try std.fmt.allocPrint(
        testing.allocator,
        "\"$0\" -q --batch --eval '{s}' --eval \"(ext:save-image \\\"$1/report\\\" :executable t :toplevel '{s})\" >/dev/null && {s}",
        .{ definition, toplevel, script },
    );
    defer testing.allocator.free(full);
    return shell(full, dir);
}

test "an executable save-image writes runs its toplevel function with the command-line arguments, without zisp on the PATH" {
    const outcome = try withExecutable(
        "(defun report () (format t \"args: ~S~%\" ext:*command-line-arguments*) (quit 3))",
        "report",
        "PATH=/usr/bin:/bin \"$1/report\" bolts --help nuts",
    );
    defer outcome.deinit();
    try testing.expectEqualStrings("args: (\"bolts\" \"--help\" \"nuts\")\n", outcome.stdout);
    try testing.expectEqual(@as(u8, 3), outcome.code);
}

test "an executable whose toplevel function returns exits with 0" {
    const outcome = try withExecutable("(defun report () (princ \"restocked\"))", "report", "\"$1/report\"");
    defer outcome.deinit();
    try testing.expectEqualStrings("restocked", outcome.stdout);
    try testing.expectEqual(@as(u8, 0), outcome.code);
}

test "an uncaught error in an executable's toplevel function prints its report and exits with 1" {
    const outcome = try withExecutable("(defun report () (error \"Stock file is empty.\"))", "report", "\"$1/report\"");
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp: error: Stock file is empty.\n", outcome.stderr);
    try testing.expectEqual(@as(u8, 1), outcome.code);
}

test "an executable saved without a toplevel function takes the options zisp takes and starts from its image" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);
    const outcome = try shell(
        "\"$0\" -q --batch --eval '(defun shelf-count () 12)' --eval '(ext:save-image \"'\"$1\"'/stock\" :executable t)' >/dev/null && " ++
            "\"$1/stock\" -q --batch --eval '(shelf-count)' && echo '(shelf-count)' | \"$1/stock\"",
        dir,
    );
    defer outcome.deinit();
    try testing.expectEqualStrings("12\nzisp 0.0.1\n* 12\n* \n", outcome.stdout);
}

test "an image saved from a file that --load loads holds no load pathname" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);
    const outcome = try shell(
        "echo '(ext:save-image \"'\"$1\"'/stock\" :executable t)' > \"$1/save.lisp\" && " ++
            "\"$0\" -q --batch --load \"$1/save.lisp\" && " ++
            "\"$1/stock\" -q --batch --eval '(list *load-pathname* *load-truename*)'",
        dir,
    );
    defer outcome.deinit();
    try testing.expectEqualStrings("(NIL NIL)\n", outcome.stdout);
}

test "the installed zisp starts with the standard functions compiled" {
    const outcome = try shell("\"$0\" -q --batch --eval \"(typep #'nconc 'compiled-function)\"", "");
    defer outcome.deinit();
    try testing.expectEqualStrings("T\n", outcome.stdout);
}

test "an executable saved from an executable holds one copy of the runtime" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);
    const outcome = try shell(
        "\"$0\" -q --batch --eval '(ext:save-image \"'\"$1\"'/first\" :executable t)' >/dev/null && " ++
            "\"$1/first\" -q --batch --eval '(ext:save-image \"'\"$1\"'/second\" :executable t)' >/dev/null && " ++
            "[ $(wc -c < \"$1/second\") -lt $(( $(wc -c < \"$1/first\") + $(wc -c < \"$0\") / 2 )) ] && echo one",
        dir,
    );
    defer outcome.deinit();
    try testing.expectEqualStrings("one\n", outcome.stdout);
}

test "a zisp whose file ends in a trailer naming more bytes than it holds runs as zisp" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);
    const outcome = try shell(
        "cat \"$0\" > \"$1/zisp\" && chmod +x \"$1/zisp\" && " ++
            "printf '\\377\\377\\377\\377\\377\\377\\377\\177\\001\\000\\000\\000\\000\\000\\000\\000ZISPEXE\\000' >> \"$1/zisp\" && " ++
            "\"$1/zisp\" --version",
        dir,
    );
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp 0.0.1\n", outcome.stdout);
}

test "an executable whose image cannot be read reports it and exits with 1" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);
    const outcome = try shell(
        "cat \"$0\" > \"$1/zisp\" && chmod +x \"$1/zisp\" && " ++
            "printf 'unusable\\010\\000\\000\\000\\000\\000\\000\\000\\001\\000\\000\\000\\000\\000\\000\\000ZISPEXE\\000' >> \"$1/zisp\" && " ++
            "\"$1/zisp\"",
        dir,
    );
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp: cannot start from the image in this executable: FileError\n", outcome.stderr);
    try testing.expectEqual(@as(u8, 1), outcome.code);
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

test "open-tcp-stream sends a request to a server and reads its response to the end" {
    var server = try quicklisp_server.Server.listen();
    try server.start(&.{.{ .path = "/stock", .body = "bolts 40\n" }});
    defer server.stop();
    const script = try std.fmt.allocPrint(testing.allocator, "ZISP_TCP_PORT={d} \"$0\" -q --batch --load tests/lisp/tcp-request.lisp", .{server.port});
    defer testing.allocator.free(script);
    const outcome = try run(script);
    defer outcome.deinit();
    try testing.expectEqualStrings(
        \\(UNSIGNED-BYTE 8)
        \\HTTP/1.1 200 OK
        \\Content-Length: 9
        \\Connection: close
        \\
        \\bolts 40
        \\
        \\T
        \\
    , outcome.stdout);
}

test "open-tcp-stream reports a connection to a port no server listens on" {
    var server = try quicklisp_server.Server.listen();
    try server.start(&.{});
    server.stop();
    const script = try std.fmt.allocPrint(testing.allocator, "\"$0\" -q --batch --eval '(ext:open-tcp-stream \"127.0.0.1\" {d})'", .{server.port});
    defer testing.allocator.free(script);
    const outcome = try run(script);
    defer outcome.deinit();
    const expected = try std.fmt.allocPrint(testing.allocator, "zisp: error: The connection to 127.0.0.1 on port {d} failed: the connection was refused or could not be made.\n", .{server.port});
    defer testing.allocator.free(expected);
    try testing.expectEqualStrings(expected, outcome.stderr);
}

test "open-tcp-stream reports a host name that does not resolve" {
    const outcome = try run("\"$0\" -q --batch --eval '(ext:open-tcp-stream \"stock.invalid\" 80)'");
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp: error: The connection to stock.invalid on port 80 failed: the host name was not found.\n", outcome.stderr);
}

test "Quicklisp installs from quicklisp.lisp, and quickload downloads and loads alexandria" {
    const allocator = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);

    var server = try quicklisp_server.Server.listen();
    const url = try std.fmt.allocPrint(allocator, "http://127.0.0.1:{d}", .{server.port});
    defer allocator.free(url);

    const client_tar = try quicklisp_server.tarDirectory(allocator, testing.io, "vendor/quicklisp-client/quicklisp", "quicklisp/");
    defer allocator.free(client_tar);
    const setup = try std.Io.Dir.cwd().readFileAlloc(testing.io, "vendor/quicklisp-client/setup.lisp", allocator, .unlimited);
    defer allocator.free(setup);
    const release = "alexandria-20261129-git";
    const alexandria_tar = try quicklisp_server.tarDirectory(allocator, testing.io, "vendor/alexandria", release ++ "/");
    defer allocator.free(alexandria_tar);
    const alexandria_tgz = try quicklisp_server.gzip(allocator, alexandria_tar);
    defer allocator.free(alexandria_tgz);
    var archive_md5: [16]u8 = undefined;
    std.crypto.hash.Md5.hash(alexandria_tgz, &archive_md5, .{});
    var tar_sha1: [20]u8 = undefined;
    std.crypto.hash.Sha1.hash(alexandria_tar, &tar_sha1, .{});

    const client_info = try std.fmt.allocPrint(allocator,
        \\(:version "2021-02-13"
        \\ :client-info-format "1"
        \\ :subscription-url "{0s}/client/quicklisp.sexp"
        \\ :canonical-client-info-url "{0s}/client/quicklisp.sexp"
        \\ :client-tar (:url "{0s}/client/quicklisp.tar" :size {1d})
        \\ :setup (:url "{0s}/client/setup.lisp" :size {2d})
        \\ :asdf (:url "{0s}/client/asdf.lisp" :size 0))
        \\
    , .{ url, client_tar.len, setup.len });
    defer allocator.free(client_info);
    const distinfo = try std.fmt.allocPrint(allocator,
        \\name: quicklisp
        \\version: 2026-11-29
        \\system-index-url: {0s}/dist/systems.txt
        \\release-index-url: {0s}/dist/releases.txt
        \\archive-base-url: {0s}/
        \\canonical-distinfo-url: {0s}/dist/quicklisp.txt
        \\distinfo-subscription-url: {0s}/dist/quicklisp.txt
        \\
    , .{url});
    defer allocator.free(distinfo);
    const releases = try std.fmt.allocPrint(allocator,
        \\# project url size file-md5 content-sha1 prefix [system-file1..system-fileN]
        \\alexandria {s}/archive/{s}.tgz {d} {x} {x} {s} alexandria.asd
        \\
    , .{ url, release, alexandria_tgz.len, &archive_md5, &tar_sha1, release });
    defer allocator.free(releases);
    const systems =
        \\# project system-file system-name [dependency1..dependencyN]
        \\alexandria alexandria alexandria asdf
        \\
    ;

    try server.start(&.{
        .{ .path = "/client/quicklisp.sexp", .body = client_info },
        .{ .path = "/client/quicklisp.tar", .body = client_tar },
        .{ .path = "/client/setup.lisp", .body = setup },
        // zisp has ASDF built in, so setup.lisp never loads this file.
        .{ .path = "/client/asdf.lisp", .body = "" },
        .{ .path = "/dist/quicklisp.txt", .body = distinfo },
        .{ .path = "/dist/releases.txt", .body = releases },
        .{ .path = "/dist/systems.txt", .body = systems },
        .{ .path = "/archive/" ++ release ++ ".tgz", .body = alexandria_tgz },
    });
    defer server.stop();

    const script = try std.fmt.allocPrint(allocator, "ZISP_QUICKLISP_SERVER={s} ZISP_QUICKLISP_HOME=\"$PWD/$1/quicklisp/\" XDG_CACHE_HOME=\"$PWD/$1/cache\" \"$0\" -q --batch --load tests/quicklisp/install-alexandria.lisp", .{url});
    defer allocator.free(script);
    const outcome = try shell(script, dir);
    defer outcome.deinit();
    try testing.expectEqualStrings("", outcome.stderr);
    try testing.expect(std.mem.endsWith(u8, outcome.stdout, "\n(1 2 3)\n"));
}

test "alexandria's test suite passes, interpreted and compiled" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [128]u8 = undefined;
    const dir = try tmpPath(&tmp, &path_buf);
    const outcome = try shell("XDG_CACHE_HOME=\"$PWD/$1\" \"$0\" -q --batch --load tests/alexandria/run-tests.lisp", dir);
    defer outcome.deinit();
    try testing.expectEqualStrings("", outcome.stderr);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, outcome.stdout, "No tests failed."));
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

/// The heap limit the tests that fill the heap run under. Under torture,
/// where every collection marks everything live, a small heap keeps
/// them short.
const filled_heap_size = if (@import("build_options").gc_torture > 0) "8MB" else "64MB";

test "a loop that keeps every cons under --heap-size signals storage-condition and stays under twice the limit" {
    var child = try std.process.spawn(testing.io, .{
        .argv = &.{ exe_path, "-q", "--heap-size", filled_heap_size, "--batch", "--eval", "(defvar *kept* nil)", "--eval", keep_every_cons },
        .stdout = .ignore,
        .stderr = .ignore,
        .request_resource_usage_statistics = true,
    });
    const term = try child.wait(testing.io);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, term);
    if (@import("build_options").gc_torture > 0) return;
    const peak = child.resource_usage_statistics.getMaxRss() orelse return error.TestUnexpectedResult;
    try testing.expect(peak < 128 * 1024 * 1024);
}

test "the heap that grows past --heap-size reports that it is exhausted and exits with 1" {
    const outcome = try run("\"$0\" -q --heap-size " ++ filled_heap_size ++ " --batch --eval '(let ((kept nil)) (loop (push (cons 1 2) kept)))'");
    defer outcome.deinit();
    try testing.expectEqualStrings("zisp: error: Heap exhausted.\n", outcome.stderr);
    try testing.expectEqual(@as(u8, 1), outcome.code);
}
