//! Saving a whole session to an image and starting a new one from it.

const std = @import("std");
const testing = std.testing;
const zisp = @import("zisp");
const value = zisp.value;
const heap_mod = zisp.heap;
const symbol_mod = zisp.symbol;
const Evaluator = zisp.eval.Evaluator;
const Value = value.Value;

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    interner: symbol_mod.Interner,
    heap: zisp.Heap,
    aw: std.Io.Writer.Allocating,
    ev: Evaluator,

    /// A session from the boot sources, or from the image at `image`.
    fn init(allocator: std.mem.Allocator, image: ?[]const u8) !*Fixture {
        const fx = try allocator.create(Fixture);
        fx.* = .{
            .arena = std.heap.ArenaAllocator.init(allocator),
            .interner = try symbol_mod.Interner.init(allocator),
            .heap = undefined,
            .aw = std.Io.Writer.Allocating.init(allocator),
            .ev = undefined,
        };
        try symbol_mod.initStandardSymbols(&fx.interner);
        fx.heap = zisp.Heap.init(fx.arena.allocator());
        fx.ev = Evaluator.init(allocator, &fx.heap, &fx.interner);
        fx.ev.out = &fx.aw.writer;
        fx.ev.io = std.testing.io;
        errdefer fx.deinit(allocator);
        try zisp.eval.registerStandardSpecialForms(&fx.ev);
        if (image) |path| {
            try zisp.builtins.registerNatives(&fx.ev);
            try zisp.builtins.registerSystem(&fx.ev);
            try zisp.builtins.image.loadPath(&fx.ev, path);
        } else {
            try zisp.builtins.registerStandard(&fx.ev);
            try zisp.builtins.registerSystem(&fx.ev);
        }
        return fx;
    }

    fn deinit(self: *Fixture, allocator: std.mem.Allocator) void {
        self.ev.deinit();
        self.aw.deinit();
        self.interner.deinit();
        self.arena.deinit();
        allocator.destroy(self);
    }

    fn evalStr(self: *Fixture, src: []const u8) !Value {
        var tk = zisp.reader.Source.init(src);
        var rd = zisp.reader.Reader.init(&tk, &self.heap, &self.interner);
        var result = value.NIL;
        while (try rd.read()) |form| result = try self.ev.evalTopLevel(form);
        return result;
    }
};

const session =
    \\(defun image-test-fn (x) (* x 7))
    \\(defparameter *image-test-value* (list 1 "two" 3.5 (expt 2 70)))
    \\(defparameter *image-test-base* (make-array 3 :element-type 'base-char :initial-contents "abc"))
    \\(defparameter *image-test-view* (make-array 2 :element-type 'base-char :displaced-to *image-test-base* :displaced-index-offset 1))
    \\(defparameter *image-test-nil* (make-array 2 :element-type nil))
    \\(defparameter *image-test-nil-view* (make-array 1 :element-type nil :displaced-to *image-test-nil*))
    \\(defclass image-test-shape () ((sides :initarg :sides :reader image-test-sides)))
    \\(defgeneric image-test-describe (shape))
    \\(defmethod image-test-describe ((shape image-test-shape))
    \\  (format nil "~d sides" (image-test-sides shape)))
    \\(let ((count 0)) (defun image-test-count () (incf count)))
    \\(image-test-count)
    \\(compile 'image-test-fn)
    \\(defun image-test-counter (n)
    \\  (let ((count n)) (flet ((bump () (setq count (+ count 1)))) (bump) (car count))))
    \\(compile 'image-test-counter)
    \\(defun image-test-stepped (x) (+ x 1))
    \\(defparameter *image-test-synonym* (make-synonym-stream '*terminal-io*))
    \\(defparameter *image-test-string* (make-string-input-stream "bolts"))
;

fn saveSession(path: []const u8) !void {
    const fx = try Fixture.init(testing.allocator, null);
    defer fx.deinit(testing.allocator);
    _ = try fx.evalStr(session);
    const form = try std.fmt.allocPrint(testing.allocator, "(ext:save-image \"{s}\")", .{path});
    defer testing.allocator.free(form);
    try testing.expect((try fx.evalStr(form)).equalsRaw(value.T));
}

test "an image of a session starts a session where its definitions work" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrint(testing.allocator, ".zig-cache/tmp/{s}/session.zimg", .{tmp.sub_path});
    defer testing.allocator.free(path);
    try saveSession(path);

    const fx = try Fixture.init(testing.allocator, path);
    defer fx.deinit(testing.allocator);
    try testing.expectEqual(@as(i64, 42), (try fx.evalStr("(image-test-fn 6)")).toFixnum());
    try testing.expect((try fx.evalStr("(compiled-function-p #'image-test-fn)")).equalsRaw(value.T));
    try testing.expect((try fx.evalStr("(equal *image-test-value* (list 1 \"two\" 3.5 (expt 2 70)))")).equalsRaw(value.T));
    try testing.expect((try fx.evalStr(
        \\(equal (image-test-describe (make-instance 'image-test-shape :sides 5)) "5 sides")
    )).equalsRaw(value.T));
    try testing.expect((try fx.evalStr(
        \\(and (typep *image-test-base* 'base-string) (typep *image-test-view* 'base-string)
        \\     (equal *image-test-view* "bc"))
    )).equalsRaw(value.T));
    try testing.expect((try fx.evalStr(
        \\(and (null (array-element-type *image-test-nil*)) (null (array-element-type *image-test-nil-view*)))
    )).equalsRaw(value.T));
    try testing.expectEqual(@as(i64, 2), (try fx.evalStr("(image-test-count)")).toFixnum());
    try testing.expect((try fx.evalStr("(equal (loop for i below 3 collect (* i i)) '(0 1 4))")).equalsRaw(value.T));
    try testing.expect((try fx.evalStr(
        \\(equal (block captured
        \\         (let ((*debugger-hook*
        \\                 (lambda (condition hook)
        \\                   (declare (ignore condition hook))
        \\                   (let ((index (- (cl::%frame-count) 1 (fifth (first (cl::%backtrace-entries 1))))))
        \\                     (return-from captured
        \\                       (list (cl::%frame-locals index) (cl::%frame-eval index '(bump))))))))
        \\           (image-test-counter 7)))
        \\       '(((n . 7) (count . 8)) 9))
    )).equalsRaw(value.T));
    try testing.expect((try fx.evalStr(
        \\(defvar *image-test-shown* nil)
        \\(defun cl::%step-prompt (form level) (declare (ignore level)) (push form *image-test-shown*) :step)
        \\(fmakunbound 'cl::%step-result)
        \\(step (list (write-to-string 5) (image-test-stepped 2)))
        \\(equal (reverse *image-test-shown*)
        \\       '((list (write-to-string 5) (image-test-stepped 2)) (write-to-string 5) (image-test-stepped 2) (+ x 1)))
    )).equalsRaw(value.T));
}

test "an image brings back composite streams open and string streams closed" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrint(testing.allocator, ".zig-cache/tmp/{s}/session.zimg", .{tmp.sub_path});
    defer testing.allocator.free(path);
    try saveSession(path);

    const fx = try Fixture.init(testing.allocator, path);
    defer fx.deinit(testing.allocator);
    try testing.expect((try fx.evalStr(
        \\(equal (list (open-stream-p *standard-input*) (open-stream-p *image-test-synonym*) (open-stream-p *image-test-string*))
        \\       '(t t nil))
    )).equalsRaw(value.T));
}

test "an image keeps the logical pathname hosts of its session" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrint(testing.allocator, ".zig-cache/tmp/{s}/hosts.zimg", .{tmp.sub_path});
    defer testing.allocator.free(path);
    {
        const fx = try Fixture.init(testing.allocator, null);
        defer fx.deinit(testing.allocator);
        _ = try fx.evalStr(
            \\(setf (logical-pathname-translations "STOCK") '(("STOCK:**;*.*.*" "/srv/stock/**/*.*")))
            \\(setf (logical-pathname-translations "ORDERS") '(("ORDERS:**;*.*.*" "/srv/orders/**/*.*")))
        );
        const form = try std.fmt.allocPrint(testing.allocator, "(ext:save-image \"{s}\")", .{path});
        defer testing.allocator.free(form);
        _ = try fx.evalStr(form);
    }

    const fx = try Fixture.init(testing.allocator, path);
    defer fx.deinit(testing.allocator);
    try testing.expect((try fx.evalStr(
        \\(and (equal (logical-pathname-translations "STOCK") '(("STOCK:**;*.*.*" "/srv/stock/**/*.*")))
        \\     (equal (logical-pathname-translations "ORDERS") '(("ORDERS:**;*.*.*" "/srv/orders/**/*.*"))))
    )).equalsRaw(value.T));
}

test "an image saves to a pathname" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const fx = try Fixture.init(testing.allocator, null);
    defer fx.deinit(testing.allocator);
    const form = try std.fmt.allocPrint(testing.allocator, "(ext:save-image #p\".zig-cache/tmp/{s}/stock.zimg\")", .{tmp.sub_path});
    defer testing.allocator.free(form);

    _ = try fx.evalStr(form);

    const saved = try tmp.dir.readFileAlloc(std.testing.io, "stock.zimg", testing.allocator, .unlimited);
    defer testing.allocator.free(saved);
    try testing.expect(std.mem.startsWith(u8, saved, "ZISPIMG"));
}

test "saving an image to something that names no file signals a type error" {
    const fx = try Fixture.init(testing.allocator, null);
    defer fx.deinit(testing.allocator);

    try testing.expectError(error.TypeError, fx.evalStr("(ext:save-image 42)"));
}

test "the same session saved twice gives the same bytes" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrint(testing.allocator, ".zig-cache/tmp/{s}/same.zimg", .{tmp.sub_path});
    defer testing.allocator.free(path);
    try saveSession(path);
    const first = try tmp.dir.readFileAlloc(std.testing.io, "same.zimg", testing.allocator, .unlimited);
    defer testing.allocator.free(first);
    try saveSession(path);
    const second = try tmp.dir.readFileAlloc(std.testing.io, "same.zimg", testing.allocator, .unlimited);
    defer testing.allocator.free(second);
    try testing.expect(std.mem.startsWith(u8, first, "ZISPIMG"));
    try testing.expectEqualSlices(u8, first, second);
}

const native_session =
    \\(defun image-native-tak (x y z)
    \\  (if (not (< y x))
    \\      z
    \\      (image-native-tak (image-native-tak (1- x) y z) (image-native-tak (1- y) z x) (image-native-tak (1- z) x y))))
    \\(let ((ext:*native-code* t)) (compile 'image-native-tak))
    \\(defvar *image-native-count* 0)
    \\(defun image-native-count-to (n)
    \\  (do () ((>= *image-native-count* n) *image-native-count*) (setq *image-native-count* (1+ *image-native-count*))))
    \\(let ((ext:*native-code* t)) (compile 'image-native-count-to))
;

const native_file_source =
    \\(eval-when (:compile-toplevel) (setq ext:*native-code* t))
    \\(defun image-native-bottom (n) (if (< n 1) (error "Reached the bottom.") n))
    \\(defun image-native-descend (n)
    \\  (1+ (image-native-bottom (1- n))))
;

/// Save a session holding machine code to `path`: one function compiled
/// at the prompt and two a fasl of `native.lisp` in `tmp` loaded.
fn saveNativeSession(tmp: *std.testing.TmpDir, path: []const u8) !void {
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "native.lisp", .data = native_file_source });
    const fx = try Fixture.init(testing.allocator, null);
    defer fx.deinit(testing.allocator);
    _ = try fx.evalStr(native_session);
    const form = try std.fmt.allocPrint(testing.allocator, "(load (compile-file \".zig-cache/tmp/{s}/native.lisp\")) (ext:save-image \"{s}\")", .{ tmp.sub_path, path });
    defer testing.allocator.free(form);
    try testing.expect((try fx.evalStr(form)).equalsRaw(value.T));
}

test "an image holding machine code runs it" {
    if (!zisp.compiler.executable_memory.supported) return error.SkipZigTest;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrint(testing.allocator, ".zig-cache/tmp/{s}/native.zimg", .{tmp.sub_path});
    defer testing.allocator.free(path);
    try saveNativeSession(&tmp, path);

    const fx = try Fixture.init(testing.allocator, path);
    defer fx.deinit(testing.allocator);
    try testing.expect((try fx.evalStr(
        \\(and (cl::%native-function-p #'image-native-tak) (eql (image-native-tak 18 12 6) 7)
        \\     (cl::%native-function-p #'image-native-count-to) (eql (image-native-count-to 4) 4))
    )).equalsRaw(value.T));
}

test "a backtrace through machine code an image holds gives the place each call was written" {
    if (!zisp.compiler.executable_memory.supported) return error.SkipZigTest;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrint(testing.allocator, ".zig-cache/tmp/{s}/native.zimg", .{tmp.sub_path});
    defer testing.allocator.free(path);
    try saveNativeSession(&tmp, path);

    const fx = try Fixture.init(testing.allocator, path);
    defer fx.deinit(testing.allocator);
    try testing.expect((try fx.evalStr(
        \\(let ((frame (first (block captured
        \\                      (let ((*debugger-hook* (lambda (condition hook)
        \\                                               (declare (ignore condition hook))
        \\                                               (return-from captured (backtrace)))))
        \\                        (image-native-descend 1))))))
        \\  (and (cl::%native-function-p #'image-native-descend)
        \\       (equal (first frame) "IMAGE-NATIVE-BOTTOM")
        \\       (equal (rest (second frame)) '(4 7))))
    )).equalsRaw(value.T));
}

test "an image whose machine code runs past its code section is refused" {
    if (!zisp.compiler.executable_memory.supported) return error.SkipZigTest;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrint(testing.allocator, ".zig-cache/tmp/{s}/native.zimg", .{tmp.sub_path});
    defer testing.allocator.free(path);
    try saveNativeSession(&tmp, path);
    const bytes = try tmp.dir.readFileAlloc(std.testing.io, "native.zimg", testing.allocator, .unlimited);
    defer testing.allocator.free(bytes);
    var key: [4]u8 = undefined;
    std.mem.writeInt(u32, &key, zisp.compiler.native.saved_key, .little);
    const found = std.mem.indexOf(u8, bytes, &key).?;
    const file_length = std.mem.readInt(u32, bytes[found + 12 ..][0..4], .little);
    std.mem.writeInt(u32, bytes[found + 16 + file_length ..][0..4], 0x7FFFFFFF, .little);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "native.zimg", .data = bytes });

    try testing.expectError(error.FileError, Fixture.init(testing.allocator, path));
}

test "saving an image with a toplevel function but not as an executable is a program error" {
    const fx = try Fixture.init(testing.allocator, null);
    defer fx.deinit(testing.allocator);

    try testing.expectError(error.ProgramError, fx.evalStr("(ext:save-image \"stock.zimg\" :toplevel 'car)"));
}

test "saving an executable whose toplevel names no function is a type error" {
    const fx = try Fixture.init(testing.allocator, null);
    defer fx.deinit(testing.allocator);

    try testing.expectError(error.TypeError, fx.evalStr("(ext:save-image \"stock\" :executable t :toplevel 42)"));
}

test "a process started from a file with no image after it has no embedded image" {
    try testing.expect(try zisp.builtins.image.embeddedImage(testing.io, testing.allocator) == null);
}

/// `runtime` followed by an image of `image_length` bytes and a trailer
/// that names `named_length`.
fn withTrailer(runtime: []const u8, image_length: usize, named_length: u64) ![]u8 {
    const image = zisp.builtins.image;
    const bytes = try testing.allocator.alloc(u8, runtime.len + image_length + image.TRAILER_BYTES);
    @memcpy(bytes[0..runtime.len], runtime);
    @memset(bytes[runtime.len..][0..image_length], 'i');
    const trailer = bytes[runtime.len + image_length ..];
    std.mem.writeInt(u64, trailer[0..8], named_length, .little);
    std.mem.writeInt(u64, trailer[8..16], 1, .little);
    @memcpy(trailer[16..], image.EXECUTABLE_MAGIC);
    return bytes;
}

test "the runtime of an executable is the bytes before its image and trailer" {
    const bytes = try withTrailer("runtime", 5, 5);
    defer testing.allocator.free(bytes);

    try testing.expectEqual(@as(usize, 7), zisp.builtins.image.runtimeLength(bytes));
}

test "a file whose trailer names more bytes than it holds is all runtime" {
    const bytes = try withTrailer("runtime", 5, 1000);
    defer testing.allocator.free(bytes);

    try testing.expectEqual(bytes.len, zisp.builtins.image.runtimeLength(bytes));
}

test "a file with no trailer, or shorter than one, is all runtime" {
    const runtime_only: [40]u8 = @splat('r');
    try testing.expectEqual(@as(usize, 40), zisp.builtins.image.runtimeLength(&runtime_only));
    try testing.expectEqual(@as(usize, 3), zisp.builtins.image.runtimeLength("abc"));
}
