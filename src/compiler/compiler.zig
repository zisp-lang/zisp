//! Compiling a lambda expression to a function the VM runs.

const std = @import("std");
const value = @import("../runtime/value.zig");
const heap = @import("../runtime/heap.zig");
const symbol_mod = @import("../runtime/symbol.zig");
const eval_mod = @import("../eval/eval.zig");
const function = @import("../eval/function.zig");
const convert = @import("convert.zig");
const infer = @import("infer.zig");
const emit = @import("emit.zig");
const ir_build = @import("ir_build.zig");
const ir = @import("ir.zig");

pub const bytecode = @import("bytecode.zig");
pub const fasl = @import("fasl.zig");
pub const vm = @import("vm.zig");
pub const executable_memory = @import("executable_memory.zig");
pub const aarch64 = @import("aarch64.zig");
pub const x86_64 = @import("x86_64.zig");
pub const decode_aarch64 = @import("decode_aarch64.zig");
pub const decode_x86_64 = @import("decode_x86_64.zig");
pub const native = @import("native.zig");

const Value = value.Value;
const Evaluator = eval_mod.Evaluator;
const Error = eval_mod.Error;

/// A compiled function for `(lambda params . body)`, given as its params
/// and body, in the null lexical environment. `defines` is the global
/// function it is compiled to be, or null.
pub fn compileLambda(ev: *Evaluator, name: ?[]const u8, params: Value, body: Value, defines: ?Value) Error!Value {
    var arena = std.heap.ArenaAllocator.init(ev.allocator);
    defer arena.deinit();
    const pins = ev.pinMark();
    defer ev.unpinTo(pins);
    try ev.pin(params);
    try ev.pin(body);

    ev.eval_depth += 1;
    defer ev.eval_depth -= 1;
    const chains = try ev.env.saveChains();
    defer ev.env.restoreChains(chains);
    ev.env.top_value = null;
    ev.env.top_function = null;

    var converter = try convert.Converter.init(ev, arena.allocator());
    const l = try converter.convertLambda(null, name, params, body, null);
    const result = try infer.run(&converter, l);
    if (defines) |sym| try infer.recordDerivedType(ev, sym, result);
    const f = try ir_build.build(ev, arena.allocator(), l, &converter.types);
    const code = try emit.compileFunction(ev, arena.allocator(), f);
    try addNativeCode(ev, arena.allocator(), f, code);
    return function.allocCompiled(ev.heap, code, &.{});
}

/// Give `code`, made from `f`, machine code too when `*native-code*` is
/// true and the backend handles `f`.
pub fn addNativeCode(ev: *Evaluator, arena: std.mem.Allocator, f: *ir.Function, code: *const bytecode.Code) Error!void {
    if (!compilingToNativeCode(ev)) return;
    const loaded = try native.compile(arena, f, code) orelse return;
    try attachNativeCode(ev, @constCast(code), loaded);
}

/// Give `code` its machine code, with the place each call in it was
/// written, and let the evaluator find it by address.
fn attachNativeCode(ev: *Evaluator, code: *bytecode.Code, loaded: native.Loaded) Error!void {
    const allocator = ev.heap.allocator;
    const sites = try allocator.alloc(bytecode.NativeSite, loaded.sites.len);
    for (loaded.sites, sites) |site, *kept| {
        kept.* = .{ .offset = site.offset, .line = 0, .column = 0, .frame = site.frame };
        const table = ev.positions orelse continue;
        if (site.form.raw == 0) continue;
        const pos = table.userPosition(site.form) orelse continue;
        if (code.native_file == null) code.native_file = try allocator.dupe(u8, pos.file);
        kept.line = @intCast(pos.line);
        kept.column = @intCast(pos.column);
    }
    try installNativeCode(ev, code, loaded.address, loaded.len, sites, try allocator.dupe(bytecode.NativeReloc, loaded.relocs));
}

fn installNativeCode(ev: *Evaluator, code: *bytecode.Code, address: usize, len: usize, sites: []const bytecode.NativeSite, relocs: []const bytecode.NativeReloc) Error!void {
    code.native_sites = sites;
    code.native_relocs = relocs;
    code.native_len = len;
    code.native = address;
    try ev.registerNativeCode(code);
}

/// Machine code a fasl or an image saved, with the symbols its
/// relocations name already this session's.
pub const SavedNative = struct {
    key: u32,
    bytes: []const u8,
    relocs: []const bytecode.NativeReloc,
    sites: []const bytecode.NativeSite,
    file: ?[]const u8,
};

/// Give `code`, whose constants are filled in, the machine code saved
/// with it, when this build can run it.
pub fn loadSavedNativeCode(ev: *Evaluator, code: *bytecode.Code, saved: SavedNative) Error!void {
    const address = try native.loadSaved(ev.allocator, saved.key, saved.bytes, saved.relocs, code.constants) orelse return;
    const allocator = ev.heap.allocator;
    if (saved.file) |file| code.native_file = try allocator.dupe(u8, file);
    try installNativeCode(ev, code, address, saved.bytes.len, try allocator.dupe(bytecode.NativeSite, saved.sites), try allocator.dupe(bytecode.NativeReloc, saved.relocs));
}

/// The machine code of `code` as a fasl or an image saves it: the words
/// its relocations name are zero.
pub fn savedNativeBytes(allocator: std.mem.Allocator, code: *const bytecode.Code) Error![]u8 {
    const live: [*]const u8 = @ptrFromInt(code.native);
    const bytes = try allocator.dupe(u8, live[0..code.native_len]);
    for (code.native_relocs) |reloc| @memset(bytes[reloc.at..][0..8], 0);
    return bytes;
}

/// The name of the variable that says whether `compile` makes machine
/// code for the functions the native backend handles.
pub const NATIVE_CODE = "*NATIVE-CODE*";

fn compilingToNativeCode(ev: *Evaluator) bool {
    const sym = ev.interner.internExtension(NATIVE_CODE) catch return false;
    const setting = symbol_mod.symbol(sym).value_cell;
    return !setting.equalsRaw(value.NIL) and !setting.equalsRaw(value.SPECIAL_UNBOUND);
}

/// The machine code for `(lambda params . body)` on `arch`, in the null
/// lexical environment, allocated with `allocator`, or null when the
/// native backend does not handle it. The words a loader patches are
/// zero, as a fasl saves them.
pub fn machineCode(ev: *Evaluator, arch: std.Target.Cpu.Arch, params: Value, body: Value, allocator: std.mem.Allocator) Error!?[]u8 {
    var arena = std.heap.ArenaAllocator.init(ev.allocator);
    defer arena.deinit();
    const pins = ev.pinMark();
    defer ev.unpinTo(pins);
    try ev.pin(params);
    try ev.pin(body);
    const chains = try ev.env.saveChains();
    defer ev.env.restoreChains(chains);
    ev.env.top_value = null;
    ev.env.top_function = null;
    var converter = try convert.Converter.init(ev, arena.allocator());
    const l = try converter.convertLambda(null, null, params, body, null);
    _ = try infer.run(&converter, l);
    const f = try ir_build.build(ev, arena.allocator(), l, &converter.types);
    const code = try emit.compileFunction(ev, arena.allocator(), f);
    const made = try native.machineCode(arch, arena.allocator(), f, code) orelse return null;
    const bytes = try allocator.dupe(u8, made.bytes);
    for (made.relocs) |reloc| @memset(bytes[reloc.at..][0..8], 0);
    return bytes;
}

/// Write the IR of `(lambda params . body)`, in the null lexical
/// environment, as text, once single-floats are unboxed where they can
/// be.
pub fn writeIr(ev: *Evaluator, name: ?[]const u8, params: Value, body: Value, w: *std.Io.Writer) Error!void {
    var arena = std.heap.ArenaAllocator.init(ev.allocator);
    defer arena.deinit();
    const pins = ev.pinMark();
    defer ev.unpinTo(pins);
    try ev.pin(params);
    try ev.pin(body);
    const chains = try ev.env.saveChains();
    defer ev.env.restoreChains(chains);
    ev.env.top_value = null;
    ev.env.top_function = null;
    var converter = try convert.Converter.init(ev, arena.allocator());
    const l = try converter.convertLambda(null, name, params, body, null);
    _ = try infer.run(&converter, l);
    const f = try ir_build.build(ev, arena.allocator(), l, &converter.types);
    try ir.selectRepresentations(f, arena.allocator());
    f.write(w, arena.allocator()) catch return Error.OutOfMemory;
}

/// Evaluate `form` by compiling it as the body of a function of no
/// arguments and calling that. A top-level `progn` is taken a form at a
/// time, so a macro one of its forms defines is there for the next.
pub fn evalCompiled(ev: *Evaluator, form: Value) Error!Value {
    if (!form.isCons()) return ev.eval(form);
    var held = ev.heap.protect();
    defer held.close();
    try held.push(form);
    if (heap.car(form).equalsRaw(try ev.interner.intern("PROGN"))) {
        var rest = heap.cdr(form);
        if (rest.equalsRaw(value.NIL)) return ev.set1(value.NIL);
        var result = value.NIL;
        while (rest.isCons()) : (rest = heap.cdr(rest)) result = try ev.evalTopLevel(heap.car(rest));
        return result;
    }
    try held.push(try ev.heap.list(held.items()[0..1]));
    const compiled = try compileLambda(ev, null, value.NIL, held.items()[1], null);
    try held.push(compiled);
    return ev.callFunction(compiled, &.{});
}

/// The code for one top-level form of a file being compiled: the body of
/// a function of no arguments.
pub fn compileTopLevelForm(ev: *Evaluator, form: Value) Error!*const bytecode.Code {
    var held = ev.heap.protect();
    defer held.close();
    try held.push(form);
    try held.push(try ev.heap.list(held.items()[0..1]));
    const compiled = try compileLambda(ev, null, value.NIL, held.items()[1], null);
    return function.asFunction(compiled).payload.compiled.code;
}
