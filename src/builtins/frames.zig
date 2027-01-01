//! The closure calls in progress, as the debugger reads them. Frame 0 is
//! the innermost call.

const std = @import("std");
const value = @import("../runtime/value.zig");
const heap = @import("../runtime/heap.zig");
const symbol_mod = @import("../runtime/symbol.zig");
const stack_mod = @import("../runtime/stack.zig");
const function = @import("../eval/function.zig");
const eval_mod = @import("../eval/eval.zig");
const env_mod = @import("../eval/env.zig");
const bytecode = @import("../compiler/bytecode.zig");
const source_pos = @import("../runtime/source_pos.zig");

const Value = value.Value;
const Evaluator = eval_mod.Evaluator;
const CallFrame = eval_mod.CallFrame;
const Error = function.NativeError;

fn evaluator(p: *anyopaque) *Evaluator {
    return Evaluator.fromOpaque(p);
}

pub fn registerFrames(ev: *Evaluator) !void {
    _ = try ev.defineNative("%FRAME-COUNT", &frameCountFn);
    _ = try ev.defineNative("%FRAME-FUNCTION-NAME", &frameFunctionNameFn);
    _ = try ev.defineNative("%FRAME-ARGUMENTS", &frameArgumentsFn);
    _ = try ev.defineNative("%FRAME-FORM", &frameFormFn);
    _ = try ev.defineNative("%FRAME-POSITION", &framePositionFn);
    _ = try ev.defineNative("%RUNNING-FORM-POSITION", &runningFormPositionFn);
    _ = try ev.defineNative("%FRAME-TAIL-CALLERS", &frameTailCallersFn);
    _ = try ev.defineNative("%FRAME-LOCALS", &frameLocalsFn);
    function.asFunction(try ev.defineNative("%FRAME-EVAL", &frameEvalFn)).preserves_values = true;
    _ = try ev.defineNative("%KEEP-CALLER-FRAME", &keepCallerFrameFn);
    function.asFunction(try ev.defineNative("%STEP", &stepFn)).preserves_values = true;
    _ = try ev.defineNative("%DEFINE-SYMBOL-MACRO", &defineSymbolMacroFn);
}

/// `(%define-symbol-macro name expansion)`: make `name` stand for
/// `expansion` wherever no binding of it is in scope.
fn defineSymbolMacroFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 2) return Error.WrongArgCount;
    const name = args[0];
    if (!name.isSymbol()) return ev.typeMismatch(name, "SYMBOL");
    const sym = symbol_mod.symbol(name);
    if (sym.special or sym.constant) return Error.ProgramError;
    const marker = try ev.heap.allocStructure(try ev.interner.intern(Evaluator.SYMBOL_MACRO_NAME), &.{args[1]});
    sym.value_cell = marker;
    return name;
}

/// `(%step thunk)`: call `thunk`, stopping at the `Step>` prompt before
/// each call form the interpreter evaluates in it.
fn stepFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    if (!function.isFunction(args[0])) return ev.typeMismatch(args[0], "FUNCTION");
    const outer = ev.stepper;
    ev.stepper.active = true;
    ev.stepper.pause_until = null;
    defer {
        ev.stepper.active = outer.active;
        ev.stepper.pause_until = outer.pause_until;
    }
    return ev.callFunction(args[0], &.{});
}

/// `(%keep-caller-frame function)`: calls to `function` keep the frame
/// that made them, even from tail position.
fn keepCallerFrameFn(p: *anyopaque, args: []const Value) Error!Value {
    _ = p;
    if (args.len != 1) return Error.WrongArgCount;
    if (!function.isFunction(args[0])) return Error.TypeError;
    function.asFunction(args[0]).keeps_caller = true;
    // A direct tail call from machine code would replace the caller.
    function.asFunction(args[0]).native_arity = std.math.maxInt(u64);
    return args[0];
}

/// The frame `index` names, counting outward from the innermost call.
fn frameAt(ev: *Evaluator, index: Value) Error!CallFrame {
    if (!index.isFixnum() or index.toFixnum() < 0) return Error.TypeError;
    const from_innermost: usize = @intCast(index.toFixnum());
    try ev.materializeNativeFrames();
    const count = ev.call_frames.items.len;
    if (from_innermost >= count) return Error.TypeError;
    return ev.call_frames.items[count - 1 - from_innermost];
}

fn frameCountFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 0) return Error.WrongArgCount;
    try ev.materializeNativeFrames();
    return Value.fromFixnum(@intCast(ev.call_frames.items.len));
}

/// The name the frame's function was defined under, as a string, or nil
/// for an anonymous function.
fn frameFunctionNameFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    const frame = try frameAt(ev, args[0]);
    const name = function.asFunction(frame.function).name orelse return value.NIL;
    return ev.heap.allocString(name);
}

fn frameArgumentsFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    const frame = try frameAt(ev, args[0]);
    return ev.heap.list(frame.args);
}

/// The form that made the call, or nil where a native made it.
fn frameFormFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    const frame = try frameAt(ev, args[0]);
    return if (frame.form.isCons()) frame.form else value.NIL;
}

/// Where the person wrote the call the frame is for, as `(file line
/// column)`, or nil where no position was recorded. A call a macro built
/// is placed where the macro's own call was written.
fn framePositionFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    const frame = try frameAt(ev, args[0]);
    if (frame.position) |written| return positionList(ev, .{ .file = written.file, .line = written.line, .column = written.column });
    return positionOf(ev, frame.form);
}

fn positionOf(ev: *Evaluator, form: Value) Error!Value {
    const table = ev.positions orelse return value.NIL;
    return positionList(ev, table.userPosition(form) orelse return value.NIL);
}

/// `(%running-form-position)`: `(file line column)` for the top-level
/// form being loaded, or nil.
fn runningFormPositionFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 0) return Error.WrongArgCount;
    return positionList(ev, ev.running_form orelse return value.NIL);
}

fn positionList(ev: *Evaluator, pos: source_pos.SourcePosition) Error!Value {
    var held = ev.heap.protect();
    defer held.close();
    try held.push(try ev.heap.allocString(pos.file));
    try held.push(Value.fromFixnum(pos.line));
    try held.push(Value.fromFixnum(pos.column));
    return ev.heap.list(held.items());
}

/// `(%frame-tail-callers index)`: the calls the frame's tail calls
/// replaced, newest first, each as `(name position arguments form)`.
fn frameTailCallersFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    _ = try frameAt(ev, args[0]);
    const index = ev.call_frames.items.len - 1 - @as(usize, @intCast(args[0].toFixnum()));
    var held = ev.heap.protect();
    defer held.close();
    var position = ev.tail_callers.items.len;
    while (position > 0) {
        position -= 1;
        const caller = ev.tail_callers.items[position];
        if (caller.frame < index) break;
        if (caller.frame > index) continue;
        const entry = held.items().len;
        try held.push(if (function.asFunction(caller.function).name) |name| try ev.heap.allocString(name) else value.NIL);
        try held.push(try positionOf(ev, caller.form));
        try held.push(try ev.heap.list(ev.tail_arguments.items[caller.args_start .. caller.args_start + caller.args_len]));
        try held.push(if (caller.form.isCons()) caller.form else value.NIL);
        const described = try ev.heap.list(held.items()[entry..]);
        while (held.items().len > entry) _ = held.pop();
        try held.push(described);
    }
    return ev.heap.list(held.items());
}

/// The variables of the function running in frame `index`: a compiled
/// function's named slots, or the lexical environment an interpreted one
/// made its innermost call in.
const Scope = union(enum) {
    chains: struct { values: ?*env_mod.Frame, functions: ?*env_mod.Frame },
    compiled: struct { code: *const bytecode.Code, slots: []const Value },
};

fn scopeOf(ev: *Evaluator, index: Value) Error!Scope {
    const frame = try frameAt(ev, index);
    const position = ev.call_frames.items.len - 1 - @as(usize, @intCast(index.toFixnum()));
    if (function.asFunction(frame.function).kind == .compiled) {
        for (ev.vm.?.frames.items) |running| {
            if (running.call_frame != position) continue;
            const slot_count = running.code.slot_names.len;
            return .{ .compiled = .{ .code = running.code, .slots = ev.vm.?.stack[running.base .. running.base + slot_count] } };
        }
    }
    if (position + 1 == ev.call_frames.items.len) return .{ .chains = .{ .values = ev.env.top_value, .functions = ev.env.top_function } };
    const mark = ev.call_frames.items[position + 1].chain_mark;
    return .{ .chains = .{ .values = ev.env.saved_chains.items[mark], .functions = ev.env.saved_chains.items[mark + 1] } };
}

/// The value of the variable in `slot`, which compiled code keeps in a
/// cell when a closure captures and assigns it.
fn slotValue(code: *const bytecode.Code, slots: []const Value, slot: usize) Value {
    return if (slots[slot].isCons() and holdsCell(code, slot)) heap.car(slots[slot]) else slots[slot];
}

fn holdsFunction(code: *const bytecode.Code, slot: usize) bool {
    return std.mem.indexOfScalar(u32, code.function_slots, @intCast(slot)) != null;
}

fn holdsCell(code: *const bytecode.Code, slot: usize) bool {
    var pc: usize = 0;
    while (pc < code.words.len) {
        const op: bytecode.Op = @fromBackingInt(@intCast(@as(u8, @truncate(code.words[pc]))));
        if (op == .make_cell and code.words[pc] >> 8 == slot) return true;
        pc += 1 + op.extraWords();
    }
    return false;
}

/// `(%frame-locals index)`: the variables of the function running in
/// frame `index`, outermost binding first, as `(symbol . value)` pairs. A
/// name bound again further in is listed once, with the inner value. A
/// special variable shows its current value.
fn frameLocalsFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 1) return Error.WrongArgCount;
    var held = ev.heap.protect();
    defer held.close();
    switch (try scopeOf(ev, args[0])) {
        .compiled => |compiled| for (compiled.code.slot_names, 0..) |sym, slot| {
            if (sym.raw == 0 or holdsFunction(compiled.code, slot)) continue;
            try addLocal(ev, &held, sym, slotValue(compiled.code, compiled.slots, slot));
        },
        .chains => |chains| {
            var scopes: std.ArrayList(*env_mod.Frame) = .empty;
            defer scopes.deinit(ev.allocator);
            var chain = chains.values;
            while (chain) |bindings| : (chain = bindings.parent) try scopes.append(ev.allocator, bindings);
            var outward = scopes.items.len;
            while (outward > 0) {
                outward -= 1;
                const bindings = scopes.items[outward];
                if (bindings.map) |map| {
                    var entries = map.iterator();
                    while (entries.next()) |entry| try addLocal(ev, &held, .{ .raw = entry.key_ptr.* }, entry.value_ptr.*);
                } else {
                    for (bindings.symbols.items, bindings.values.items) |sym, val| try addLocal(ev, &held, sym, val);
                }
            }
        },
    }
    return ev.heap.list(held.items());
}

fn addLocal(ev: *Evaluator, held: *stack_mod.Region, sym: Value, binding: Value) Error!void {
    if (ev.symbolMacroExpansion(binding) != null) return;
    const current = if (binding.equalsRaw(value.SPECIAL_DYNAMIC)) symbol_mod.symbol(sym).value_cell else binding;
    if (current.equalsRaw(value.SPECIAL_UNBOUND)) return;
    for (held.items()) |pair| {
        if (heap.car(pair).equalsRaw(sym)) return heap.setCdr(ev.heap, pair, current);
    }
    try held.push(try ev.heap.allocCons(sym, current));
}

/// `(%frame-eval index form)` evaluates `form` with the variables of
/// the function running in frame `index` in scope. A compiled function's
/// variables are copies, so assigning one changes only the copy.
fn frameEvalFn(p: *anyopaque, args: []const Value) Error!Value {
    const ev = evaluator(p);
    if (args.len != 2) return Error.WrongArgCount;
    const scope = try scopeOf(ev, args[0]);
    const mark = try ev.env.saveChains();
    defer ev.env.restoreChains(mark);
    switch (scope) {
        .chains => |chains| {
            ev.env.top_value = chains.values;
            ev.env.top_function = chains.functions;
            return ev.eval(args[1]);
        },
        .compiled => |compiled| {
            ev.env.top_value = null;
            ev.env.top_function = null;
            const variables = try ev.env.pushValueFrame();
            defer ev.env.popValueFrame();
            const functions = try ev.env.pushFunctionFrame();
            defer ev.env.popFunctionFrame();
            for (compiled.code.slot_names, 0..) |sym, slot| {
                if (sym.raw == 0) continue;
                const bindings = if (holdsFunction(compiled.code, slot)) functions else variables;
                try bindings.bind(ev.env.frameAllocator(), sym, slotValue(compiled.code, compiled.slots, slot));
            }
            return ev.eval(args[1]);
        },
    }
}
