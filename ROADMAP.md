# Roadmap

Zisp is a Common Lisp implementation written in Zig, targeting the ANSI INCITS 226-1994 standard. This roadmap is **compliance-driven**: each phase requires a slice of the [ansi-test](https://gitlab.common-lisp.net/ansi-test/ansi-test) suite that the implementation must pass before moving on.

The phases below are sequential. Earlier phases establish the runtime substrate; later phases lean on it.

**Stall-proofing.** Items historically prone to "I built something, call it done" have an explicit acceptance criterion embedded in the bullet: a specific test, corpus size, performance number, or cross-implementation diff. "Done" means the named criterion passes, not "I wrote the code." Items that can't be implementation-defined upfront (codegen backend, comptime-Lisp surface, embedded target choice) require a written design doc as a prerequisite, not after-the-fact justification.

---

Phase 0: Foundations

Establish the project skeleton and the lowest-level data representation everything else will be built on. No Lisp code runs yet.

- [x] 0.1. Build system
  - [x] 0.1.1. `build.zig` with `zig build`, `zig build tests`, `zig build run`
  - [x] 0.1.2. Module layout: `src/runtime/`, `src/reader/`, `src/eval/`, `src/builtins/`, `src/repl/`
  - [x] 0.1.3. Test runner wired into `zig build tests`
  - [x] 0.1.4. CI configuration (GitHub Actions) running tests on Linux. Local development on macOS catches Darwin issues; redundant macOS CI not needed. Windows out of scope (see Non-Goals)
  - [x] 0.1.5. `zig fmt` enforced in CI
  - [x] 0.1.6. Build options: `-Doptimize`, `-Dansi-tests=true`, `-Dprofile`, `-Dfreestanding` (Phase 10 placeholder)
  - [x] 0.1.7. `zig build ansi-test` step that invokes `tests/run-ansi.sh`
- [x] 0.2. Value representation
  - [x] 0.2.1. Decide tagging scheme (recommend low-3-bit pointer tagging on 64-bit)
    - [x] 0.2.1.1. Tag layout document committed to repo (`docs/tagging.md`)
    - [x] 0.2.1.2. `000` — fixnum (61-bit signed)
    - [x] 0.2.1.3. `001` — cons pointer
    - [x] 0.2.1.4. `010` — symbol pointer
    - [x] 0.2.1.5. `011` — heap object pointer (string, vector, etc.) with secondary type byte
    - [x] 0.2.1.6. `100`–`111` — reserved for immediates (characters, booleans, single-float, special markers)
  - [x] 0.2.2. `Value` type as a `packed struct` or `u64` newtype with helper accessors
  - [x] 0.2.3. Constructors: `fixnum(i61)`, `cons(*Cons)`, `sym(*Symbol)`, etc.
  - [x] 0.2.4. Type predicates: `isFixnum`, `isCons`, `isSymbol`, `isAtom`, `isNil`, `isTrue`
  - [x] 0.2.5. Untagging helpers with `comptime` type checks
  - [x] 0.2.6. `NIL` and `T` as compile-time constants — currently `pub var` populated by `initStandardSymbols` since they need real symbol-table addresses; revisit if compile-time interning becomes possible
  - [x] 0.2.7. Unit tests for round-tripping every immediate type
- [x] 0.3. Heap layout
  - [x] 0.3.1. `Cons` struct (`car: Value`, `cdr: Value`) — exactly 16 bytes
  - [x] 0.3.2. Generic `HeapObject` header (type tag, size, GC flags) — sized for future mark bits
  - [x] 0.3.3. Allocator interface plumbing — runtime accepts any `std.mem.Allocator`
  - [x] 0.3.4. Bump/arena allocator as the Phase 0 default (GC arrives in Phase 5)
  - [x] 0.3.5. `cons(car, cdr)` and `car(v)` / `cdr(v)` / `setCar` / `setCdr`
  - [x] 0.3.6. Stress test: allocate and traverse a 1M-cell list
- [x] 0.4. Symbols and interning
  - [x] 0.4.1. `Symbol` struct: name, value cell, function cell, plist, package pointer (Phase 4)
  - [x] 0.4.2. Global intern table (hash map keyed by name)
  - [x] 0.4.3. `intern(name)` returns canonical symbol pointer
  - [x] 0.4.4. Pre-intern at startup: `NIL`, `T`, `QUOTE`, `LAMBDA`, `&REST`, `&OPTIONAL`, `&KEY`, `&BODY`, `&AUX`, `&WHOLE`, `&ENVIRONMENT`, `&ALLOW-OTHER-KEYS`
  - [x] 0.4.5. Case folding policy (default: upcase on read) — interner is case-sensitive; case folding lives in the Phase 1 reader (1.1.11)
- [x] 0.5. Debug printer
  - [x] 0.5.1. Minimal `print(value)` — enough to inspect from Zig tests, not yet ANSI-compliant
  - [x] 0.5.2. Cycle-safe (uses a small `seen` set)
- [x] 0.6. Driver / CLI surface (minimum viable)
  - [x] 0.6.1. `zisp --version` prints version and exits 0
  - [x] 0.6.2. `zisp --help` prints usage and exits 0
  - [x] 0.6.3. Argument parser scaffold (will grow `--eval`, `--load`, `--batch` in Phase 2)
  - [x] 0.6.4. Exit-code conventions documented (`docs/cli.md`): 0 success, 1 user error, 2 internal error, 3 test failures
- [x] 0.7. ansi-test infrastructure
  - [x] 0.7.1. `vendor/ansi-test/` submodule added (GPL — kept separate, not redistributed inside our tree)
  - [x] 0.7.2. `tests/run-ansi.sh` harness stub committed (categories enumerated, prerequisite checks, TODO markers for invocation)
  - [x] 0.7.3. `docs/ansi-test.md` explaining how to run, how categories map to phases, where the rt framework lives
  - [x] 0.7.4. Submodule clone / update instructions in README
- [x] 0.8. Logging and tracing
  - [x] 0.8.1. Categorical logger: `gc`, `reader`, `eval`, `compile`, `cli`
  - [x] 0.8.2. Compile-out at `ReleaseFast`. In `Debug` and `ReleaseSafe` the `ZISP_LOG` env var picks the categories
  - [x] 0.8.3. `*trace-output*` placeholder (real version Phase 4 once streams exist)
  - [x] 0.8.4. The runtime logger writes to `*trace-output*`, replacing the `trace_output_stream` placeholder in `src/runtime/log.zig`. Acceptance: with the `gc` category on, binding `*trace-output*` to a string stream captures the collector's log lines
- [x] 0.9. Documentation scaffold
  - [x] 0.9.1. `docs/` directory with `tagging.md`, `cli.md`, `ansi-test.md` stubs
  - [x] 0.9.2. README updated with build / test / run instructions

Exit criteria: can construct, traverse, mutate, and print arbitrary cons trees from Zig. All Phase 0 unit tests green. `tests/run-ansi.sh` runs and reports `STUB:` lines for every category (proves submodule + binary plumbing work end-to-end).

---

Phase 1: The Reader and Printer

A round-trippable reader/printer is the first externally visible milestone.

- [x] 1.1. Tokenizer
  - [x] 1.1.1. Whitespace: space, tab, newline, CR, page
  - [x] 1.1.2. Line comments (`;` to end of line)
  - [x] 1.1.3. Block comments (`#| ... |#`) with proper nesting
  - [x] 1.1.4. Integer literals (decimal, with optional sign)
  - [x] 1.1.5. Radix prefixes: `#b`, `#o`, `#x`, `#nnR`
  - [x] 1.1.6. Float literals (`1.0`, `1e10`, `1.5d0`). Acceptance: 100-value corpus in `tests/lisp/float-literal-corpus.lisp` covering normal floats, subnormals, smallest/largest representable, precision-edge cases (e.g. `1.0000001`), exponent variants (`e`, `s`, `f`, `d`, `l`); each parses to the bitwise-exact `f32`/`f64` SBCL produces. Tokenizer recognizes the lexeme; numeric value parsing waits until this bullet's corpus passes.
  - [x] 1.1.7. Ratio literals (`1/2`) — unevaluated until Phase 4
  - [x] 1.1.8. String literals with `\"` and `\\` escapes
  - [x] 1.1.9. Character literals: `#\a`, `#\Space`, `#\Newline`, `#\Tab`, `#\U+XXXX`
  - [x] 1.1.10. Keywords (`:foo` → symbol in `KEYWORD` package, stubbed until Phase 4)
  - [x] 1.1.11. Symbol parsing including `|escaped pipes|` and backslash escapes
- [x] 1.2. Reader
  - [x] 1.2.1. Recursive-descent parser returning `Value`
  - [x] 1.2.2. Lists with proper handling of `.` for dotted pairs
  - [x] 1.2.3. Empty list reads as `NIL`
  - [x] 1.2.4. `'x` → `(quote x)`
  - [x] 1.2.5. `` `x `` → `(quasiquote x)`
  - [x] 1.2.6. `,x` → `(unquote x)`
  - [x] 1.2.7. `,@x` → `(unquote-splicing x)`
  - [x] 1.2.8. `#'fn` → `(function fn)`
  - [x] 1.2.9. `#(...)` → vector literal (stub vector type)
  - [x] 1.2.10. `#+feature` / `#-feature` conditional reading including compound expressions: `(or sbcl ccl)`, `(and unix (not aix))`, `(not (or windows darwin))`, arbitrarily nested. Acceptance: 30 forms in `tests/lisp/feature-expr-corpus.lisp` evaluate identically to SBCL given matching `*features*`. At least 10 forms must be nested ≥4 levels deep; at least 5 must mix `and`/`or`/`not`
  - [x] 1.2.11. Reader macro dispatch table (so users can extend later)
  - [x] 1.2.12. Source position tracking on every cons (for error reporting)
  - [x] 1.2.13. Error type hierarchy: `EndOfInput`, `UnbalancedParens`, `BadToken`
- [x] 1.3. Printer
  - [x] 1.3.1. `prin1` (readable, with escapes)
  - [x] 1.3.2. `princ` (human, no escapes)
  - [x] 1.3.3. `print` (newline + prin1 + space)
  - [x] 1.3.4. Variables: `*print-readably*`, `*print-escape*`, `*print-base*`, `*print-radix*`
  - [x] 1.3.5. Cycle detection (`*print-circle*`) — at least the safe-from-infinite-loop minimum
- [x] 1.4. Source position tracking
  - [x] 1.4.1. `(file, line, column)` recorded per cons during read
  - [x] 1.4.2. Reader errors include source position
- [x] 1.5. Test harness
  - [x] 1.5.1. Golden-file tests: read a `.lisp` fixture file, print it, diff against expected
  - [x] 1.5.2. Property test: `read(print(x)) == x` for randomly generated values
  - [x] 1.5.3. Reader-only mode in `tests/run-ansi.sh`: parse every file in `vendor/ansi-test/reader/` without evaluating, count parse failures
  - [x] 1.5.4. Fuzzing target: `zig build fuzz-reader` driven by stdlib fuzz infrastructure

Exit criteria: reader/printer round-trips every form in the ansi-test reader category.

ansi-test slice: `reader/` (17 files), `printer/` (39 files)

Compliance milestone: ~3% of total `.lsp` files parse without error (reader-only — no evaluation yet).

---

Phase 2: Evaluator and Special Forms

A tree-walking evaluator sufficient to run hand-written Lisp.

- [x] 2.1. Environment
  - [x] 2.1.1. Lexical environment as a linked list of frames
  - [x] 2.1.2. Frame = parallel arrays of symbols and values (or hash map past a threshold)
  - [x] 2.1.3. Lookup: walk frames, fall back to symbol's global value cell
  - [x] 2.1.4. Separate function namespace (Lisp-2): `symbol-function` distinct from `symbol-value`
- [x] 2.2. `eval` core
  - [x] 2.2.1. Self-evaluating forms (numbers, strings, characters, keywords, T, NIL)
  - [x] 2.2.2. Symbol evaluation (variable lookup)
  - [x] 2.2.3. List evaluation: dispatch on `car`
    - [x] 2.2.3.1. Special form dispatch table
    - [x] 2.2.3.2. Macro expansion (Phase 3 fills this in; stub now)
    - [x] 2.2.3.3. Function application
- [x] 2.3. Special forms
  - [x] 2.3.1. `quote`
  - [x] 2.3.2. `if`
  - [x] 2.3.3. `progn`
  - [x] 2.3.4. `setq` (multiple pairs)
  - [x] 2.3.5. `let` and `let*`
  - [x] 2.3.6. `flet`, `labels`
  - [x] 2.3.7. `lambda` (returns closure)
  - [x] 2.3.8. `function` (looks up function namespace)
  - [x] 2.3.9. `block` and `return-from`
  - [x] 2.3.10. `tagbody` and `go` including: backward jumps (loop construction), forward jumps, jumps out of nested `tagbody` (target tag in outer scope), `go` from inside an `unwind-protect` cleanup (cleanup runs, jump completes), `go` to a tag in dynamically-distant scope (must error if tag is no longer in scope). Acceptance: 8 cases in `tests/lisp/tagbody-corpus.lisp` diffed against SBCL
  - [x] 2.3.11. `catch` and `throw` including: throw past 5+ frames, throw to a tag established by an outer caller, throw from inside an `unwind-protect` (cleanup runs first, throw completes), throw to non-existent tag (signals `control-error`), interaction with multiple values (thrown values match `multiple-value-list` semantics). Acceptance: 6 cases in `tests/lisp/catch-throw-corpus.lisp`
  - [x] 2.3.12. `unwind-protect` (full version waits for Phase 6, stub now)
  - [x] 2.3.13. `the` (type declaration — accept and ignore for now)
  - [x] 2.3.14. `declare` parsing (accept and ignore most)
  - [x] 2.3.15. `multiple-value-bind`, `multiple-value-call`, `values`, `values-list`, `multiple-value-prog1`, `multiple-value-list`. `multiple-value-call` MUST handle multiple producers correctly: `(multiple-value-call #'list (values 1 2) (values 3 4))` returns `(1 2 3 4)`. Acceptance: 8 cases in `tests/lisp/multiple-values-corpus.lisp` covering 0-value producers, 1-value producers, many-value producers, and mixing producers with regular forms in the same call
  - [x] 2.3.16. `eval-when` (Phase 3 makes this load-bearing)
- [x] 2.4. Function calls and lambda lists
  - [x] 2.4.1. Required parameters
  - [x] 2.4.2. `&optional` with default forms and supplied-p flags
  - [x] 2.4.3. `&rest`
  - [x] 2.4.4. `&key` with default forms and supplied-p. Includes: `&allow-other-keys` in lambda list, `:allow-other-keys t` from caller side overriding lambda-list strictness, duplicate keys (first wins per CLHS 3.4.1.4.1), odd-argument-count errors at call site, interaction with `&rest` (rest list contains the keyword/value pairs). Acceptance: 25 cases in `tests/lisp/key-args-corpus.lisp` covering each behavior independently; cross-tested against SBCL
  - [x] 2.4.5. `&aux`
  - [x] 2.4.6. Argument-count checking with proper error messages
  - [x] 2.4.7. Closures capturing lexical environment
  - [x] 2.4.8. Tail calls — `(defun f () (f))` runs 10 seconds without stack overflow (trampoline acceptable here; real TCO is 9.2.6, don't conflate)
  - [x] 2.4.9. Multiple return values plumbed through call sites
- [x] 2.5. Minimal built-in functions
  - [x] 2.5.1. `cons`, `car`, `cdr`, `caar` … `cddddr`, `first` … `tenth`, `nth`, `nthcdr`
  - [x] 2.5.2. `list`, `list*`, `append`, `reverse`, `nreverse`, `length`
  - [x] 2.5.3. `eq`, `eql`, `equal`, `equalp`
  - [x] 2.5.4. `atom`, `consp`, `listp`, `null`, `endp`, `symbolp`, `numberp`, `integerp`, `stringp`
  - [x] 2.5.5. Fixnum arithmetic: `+`, `-`, `*`, `/`, `mod`, `rem`, `1+`, `1-`, `abs`, `min`, `max`
  - [x] 2.5.6. Comparisons: `=`, `/=`, `<`, `>`, `<=`, `>=`, `zerop`, `plusp`, `minusp`, `oddp`, `evenp`
  - [x] 2.5.7. `not`, `and` (special form), `or` (special form), `when`, `unless`, `cond` (as macros once Phase 3 lands)
  - [x] 2.5.8. `funcall`, `apply`
  - [x] 2.5.9. `mapcar`, `mapc`, `mapcan` over lists, INCLUDING multi-list forms: `(mapcar #'+ '(1 2 3) '(10 20 30)) => (11 22 33)`; stops at shortest list. Sequence-generic `map`/`map-into` come at 4.2 once vectors exist
- [x] 2.6. REPL
  - [x] 2.6.1. Read–eval–print loop in `src/repl/`
  - [x] 2.6.2. `*`, `**`, `***` and `+`, `++`, `+++` history variables
  - [x] 2.6.3. Error → break loop with `:abort` and `:continue` options (full version Phase 6)
  - [x] 2.6.4. Line editing in the interactive REPL when input is a terminal: moving the cursor with the arrow keys, deleting and inserting within the line, and recalling earlier lines with up and down. Input that is not a terminal is read as it is now. Acceptance: a test drives the REPL through a pseudo-terminal, edits a line with the arrow keys, recalls the previous line, and gets the results of the edited forms
  - [x] 2.6.5. Ctrl-C interrupts the running form and enters the debugger with a restart that resumes it and one that returns to the top level, instead of ending the process. Acceptance: a test drives the REPL through a pseudo-terminal, starts `(loop)`, sends SIGINT, picks the top-level restart, and evaluates `(+ 1 2)` to get `3`
- [x] 2.7. Driver / CLI surface (Phase 2 expansion)
  - [x] 2.7.1. `--eval EXPR` / `-e` — read, eval, print, repeat for each occurrence
  - [x] 2.7.2. `--load FILE` / `-l` — load a Lisp file
  - [x] 2.7.3. `--batch` — no REPL after processing args; exit when done
  - [x] 2.7.4. `--quiet` / `-q` — suppress banner
  - [x] 2.7.5. `--script FILE` — treat first arg as script, remaining args bound to a variable
  - [x] 2.7.6. `--` separator: end-of-options
  - [x] 2.7.7. Exit code propagates from uncaught errors / `(quit N)`
- [x] 2.8. Minimal "batch" builtins required by the test harness
  - [x] 2.8.1. `load` (file path, no `:if-does-not-exist` yet)
  - [x] 2.8.2. `quit` / `exit` with optional integer status
  - [x] 2.8.3. `*standard-output*` writes via Zig's I/O
  - [x] 2.8.4. `format t` with at least `~A`, `~S`, `~D`, `~%`
  - [x] 2.8.5. `*features*` populated (`:zisp`, `:ansi-cl`, host OS, host arch)
- [x] 2.9. Test harness goes live
  - [x] 2.9.1. Fill in `--eval` invocation TODO in `tests/run-ansi.sh`
  - [x] 2.9.2. Parse `PASS=N FAIL=M` from output, accumulate per category
  - [x] 2.9.3. Print per-phase summary (mapping categories to ROADMAP phases)
  - [x] 2.9.4. Non-zero exit on any failures
  - [x] 2.9.5. CI runs `zig build ansi-test` and tracks the pass rate

Exit criteria: REPL evaluates non-trivial recursive functions (factorial, naive fib, list reversal, ackermann within reason). `tests/run-ansi.sh cons` produces real pass/fail numbers.

ansi-test slice: `cons/` (72), `eval-and-compile/` (26), `symbols/` (16, subset), `data-and-control-flow/` (77, subset)

Compliance milestone: ~15% of total tests pass (most cons + flow tests; symbol tests need package work in Phase 4).

---

Phase 3: Macros

Macros are what make the rest of Common Lisp implementable *in Lisp*.

- [x] 3.1. `defmacro` machinery
  - [x] 3.1.1. `defmacro` special form / top-level definer
  - [x] 3.1.2. Macro lambda lists with full destructuring. Split per feature:
    - [x] 3.1.2a. Single-level destructuring: required params, `&optional`, `&rest`, `&key`. 6 cases in `tests/lisp/destructuring/basic.lisp`
    - [x] 3.1.2b. `&body` with declare/docstring extraction at body position. 4 cases
    - [x] 3.1.2c. `&whole` captures the full unparsed form. 3 cases
    - [x] 3.1.2d. `&environment` captures the macroexpansion env (verified by nested `macroexpand` inside the macro body). 3 cases
    - [x] 3.1.2e. Nested destructuring patterns (one level deep). 5 cases
    - [x] 3.1.2f. Nested patterns to arbitrary depth + recursive `&optional`/`&rest`/`&key` inside nested patterns. 5 cases
    - [x] 3.1.2g. Integration: `vendor/ansi-test/data-and-control-flow/destructuring-bind*.lsp` ≥ 95% pass rate; 30-form `tests/lisp/macro-destructuring-corpus.lisp` expands `equal` to SBCL
  - [x] 3.1.3. Macro expansion happens before evaluation in `eval`
  - [x] 3.1.4. `macroexpand-1` and `macroexpand` built-ins
  - [x] 3.1.5. `*macroexpand-hook*`
  - [x] 3.1.6. Macroexpansion preserves source positions. After `macroexpand-1`, the position table for the result satisfies: (a) forms passing through verbatim from the input retain their pre-expansion position; (b) forms synthesized by the macro carry the macro definition form's position. Acceptance: 10 NON-TRIVIAL macros in `tests/lisp/macroexpand-positions.lisp` (each synthesizes new forms, wraps user code in additional structure, or nests another macro expansion — pass-through identity macros disqualified); each is macroexpanded and the result's position table walked to assert the rule above. Verified by direct position-table API. Runtime-error integration (errors inside expansions report the user's call-site) is folded into 6.5.3
- [x] 3.2. Backquote
  - [x] 3.2.1. Backquote → `(quasiquote ...)` reader transform
  - [x] 3.2.2. Quasiquote expander producing equivalent `cons`/`list`/`append` calls
  - [x] 3.2.3. `,@` splicing — `(equal (eval ``(a ,@'(b c) d)) '(a b c d))` and 20 similar cases pass
  - [x] 3.2.4. Nested backquote. Split into 4 milestones:
    - [x] 3.2.4a. Implement basic backquote algorithm at depth 1 (`'`, `,`, `,@`). 10 simple forms in `tests/lisp/backquote-basic.lisp` expand correctly
    - [x] 3.2.4b. Implement nesting (depth 2+): each backquote increments a depth counter, each unquote decrements; only depth-0 unquotes evaluate. 10 nested forms expand correctly
    - [x] 3.2.4c. CLtL2 Appendix C examples — every form in sections C.1–C.4 (~12 forms, the Steele test cases — historically tricky) expands `equal` to SBCL's expansion
    - [x] 3.2.4d. Extended corpus — 38 additional forms with nesting depth ≥3 mixing `,`/`,@` at multiple levels, all `equal` to SBCL
  - [x] 3.2.5. Edge cases: `` `,x ``, `` `,@x `` at top level error correctly; `` ``(,(,x)) `` evaluates without crashing
- [x] 3.3. Hygiene helpers
  - [x] 3.3.1. `gensym` with `*gensym-counter*`
  - [x] 3.3.2. `gentemp`
  - [x] 3.3.3. Documented gotcha: CL macros are *not* hygienic; this is by design
- [x] 3.4. Compile-time control
  - [x] 3.4.1. `eval-when` per CLHS 3.2.3.1. Split:
    - [x] 3.4.1a. Top-level `eval-when` with each single situation: `:compile-toplevel`, `:load-toplevel`, `:execute` (3 cases)
    - [x] 3.4.1b. Top-level `eval-when` with situation combinations (`:compile-toplevel :load-toplevel`, etc.) — all 7 non-empty subsets (7 cases)
    - [x] 3.4.1c. `eval-when` nested inside `progn` at top level — same 7 subsets (7 cases)
    - [x] 3.4.1d. `eval-when` in non-top-level position behaves per CLHS rules (situations other than `:execute` ignored). 4 cases
    - [x] 3.4.1e. Deprecated situation keywords (`compile`/`load`/`eval`) accepted with warning. 3 cases
    - [x] 3.4.1f. Full state-table coverage: 21 cases in `tests/lisp/eval-when-corpus.lisp` (one per cell of 3-situation × 7-position table); each produces exactly SBCL's output. Diff is empty
  - [x] 3.4.2. Top-level form processing distinguishes file-compile from REPL (required for 3.4.1 to be testable). `*compile-file-pathname*`, `*compile-file-truename*`, `*load-pathname*`, `*load-truename*` populated correctly during their respective operations
- [x] 3.5. Standard macros implementable now in Lisp (each is one session — implement, test, commit)
  - [x] 3.5.1a. `when`, `unless`
  - [x] 3.5.1b. `cond`
  - [x] 3.5.1c. `case`, `ecase`, `ccase`
  - [x] 3.5.1d. `typecase`, `etypecase`, `ctypecase`
  - [x] 3.5.2. `and`, `or` reimplemented as macros over `if`
  - [x] 3.5.3. `prog1`, `prog2`
  - [x] 3.5.4a. `push`, `pop`
  - [x] 3.5.4b. `pushnew` (with `:test` and `:key`)
  - [x] 3.5.5. `incf`, `decf` (require `setf` infrastructure)
- [x] 3.6. `setf`
  - [x] 3.6.1. `setf` as a macro dispatching on the place form
  - [x] 3.6.2. Built-in setf expanders (one session each):
    - [x] 3.6.2a. `(setf car)`, `(setf cdr)`
    - [x] 3.6.2b. `(setf nth)`, `(setf elt)`
    - [x] 3.6.2c. `(setf aref)` (for vectors; multi-dim deferred to 4.3)
    - [x] 3.6.2d. `(setf gethash)`
    - [x] 3.6.2e. `(setf symbol-value)`, `(setf symbol-function)`, `(setf symbol-plist)`
    - [x] 3.6.2f. `(setf get)` (property list)
  - [x] 3.6.3. `defsetf` short form, then `defsetf` long form. Long form is NOT skippable: a `defsetf` for `(my-getter obj k)` with side-effecting subforms must call each subform exactly once
  - [x] 3.6.4. `define-setf-expander` (long form). Acceptance: `tests/lisp/setf-expander-corpus.lisp` contains 5 expanders covering: side-effect ordering (each subform evaluated once, left-to-right), multiple store-variables (e.g. for `gethash` returning two values), environment capture, getting and setting share computed temporary, and a generic-function-style place
  - [x] 3.6.5. `get-setf-expansion` returns the 5-value protocol (temps, vals, store-vars, store-form, access-form) per CLHS 5.1.1.2
- [x] 3.7. ansi-test framework boots
  - [x] 3.7.1. `vendor/ansi-test/rt-package.lsp` loads without error
  - [x] 3.7.2. `vendor/ansi-test/rt.lsp` loads — defines `deftest`, `do-tests`, `pending-tests`
  - [x] 3.7.3. `vendor/ansi-test/gclload1.lsp` runs end-to-end
  - [x] 3.7.4. `(deftest trivial 1 1)` registers, `(do-tests)` reports it as passing
  - [x] 3.7.5. The `:cl-test` package can be entered

Exit criteria: `when`, `unless`, `cond`, `and`, `or` are defined as macros (not special forms). All `setf` places used internally work. The rt framework loads and runs a synthetic test — meaning every subsequent phase can use `(deftest)` directly.

ansi-test slice: full `cons/`, `eval-and-compile/`, `data-and-control-flow/`, plus the subset of `symbols/` and `printer/` not requiring full type infrastructure.

Compliance milestone: ~30% of total tests pass.

---

Phase 4: Core Data Types

Fill out the type system so real CL programs can load.

- [x] 4.1. Strings
  - [x] 4.1.1. `simple-string` (immutable-by-convention, contiguous)
  - [x] 4.1.2. `string` (mutable, may have fill pointer)
  - [x] 4.1.3. `make-string`, `string=`, `string-equal`, `string<`
  - [x] 4.1.4. `char`, `schar`, `(setf char)`, `(setf schar)`
  - [x] 4.1.5. `string-upcase`, `string-downcase`, `string-capitalize` and destructive variants
  - [x] 4.1.6. `string-trim`, `string-left-trim`, `string-right-trim`
  - [x] 4.1.7. `concatenate 'string ...`
  - [x] 4.1.8. `format` — at least `~A`, `~S`, `~D`, `~%`, `~~`, `~*`, `~&`, `~T`
  - [x] 4.1.9. `format` advanced directives: `~[`, `~]`, `~{`, `~}`, `~^`, `~?`, `~/foo:bar/`. Acceptance: `vendor/ansi-test/printer/format*.lsp` pass rate ≥ 90%. NOT deferrable: "later" was the historic bail surface
- [x] 4.2. Sequences (generic over lists/vectors/strings)
  - [x] 4.2.1. `length`, `elt`, `(setf elt)`, `subseq`, `copy-seq`
  - [x] 4.2.2. `map`, `map-into`
  - [x] 4.2.3. `reduce`, `count`, `count-if`, `count-if-not`
  - [x] 4.2.4. `find`, `find-if`, `find-if-not`, `position`, `position-if`
  - [x] 4.2.5. `remove`, `remove-if`, `delete`, `delete-if` (and `-not` variants)
  - [x] 4.2.6. `substitute`, `nsubstitute`
  - [x] 4.2.7. `sort`, `stable-sort`, `merge`. `sort` is destructive, not required to be stable; `stable-sort` IS stable. Acceptance: `tests/lisp/stable-sort.lisp` sorts 1000 `(key index)` pairs by key — for every pair of equal-key elements, the index ordering is preserved (the stability check). `:key` and `:test` honored on all three; `merge` preserves stability when both inputs are sorted
  - [x] 4.2.8. `concatenate`, `reverse`, `nreverse`
- [x] 4.3. Vectors and arrays
  - [x] 4.3.1. One-dimensional vectors with element-type and fill-pointer support
  - [x] 4.3.2. `make-array` with `:element-type`, `:initial-element`, `:initial-contents`, `:adjustable`, `:fill-pointer`, `:displaced-to`. Acceptance: `tests/lisp/array-options-corpus.lisp` covers the (displaced/adjustable/fill-pointer) × (general/specialized element-type) interaction matrix — at least 12 cases — including: displaced-to an adjustable array, adjusting a displaced array, fill-pointer on a displaced array, displaced-to with an offset, and the spec-required errors for invalid combinations
  - [x] 4.3.3. Multi-dimensional arrays (row-major layout)
  - [x] 4.3.4. `aref`, `(setf aref)`, `row-major-aref`
  - [x] 4.3.5. `array-rank`, `array-dimensions`, `array-total-size`
  - [x] 4.3.6. Specialized arrays (at least `bit-vector` and `(unsigned-byte 8)`)
  - [x] 4.3.7. `vector-push`, `vector-push-extend`, `vector-pop`
  - [x] 4.3.8. `adjust-array`
- [x] 4.4. Hash tables
  - [x] 4.4.1. `make-hash-table` with `:test`, `:size`, `:rehash-size`, `:rehash-threshold`
  - [x] 4.4.2. Tests: `eq`, `eql`, `equal`, `equalp`
  - [x] 4.4.3. `gethash`, `(setf gethash)`, `remhash`, `clrhash`
  - [x] 4.4.4. `maphash`, `with-hash-table-iterator`
  - [x] 4.4.5. `hash-table-count`, `hash-table-size`, `hash-table-test`
- [x] 4.5. Numeric tower
  - [x] 4.5.1. Bignums (arbitrary-precision integers). Split:
    - [x] 4.5.1a. Decision: wrap Zig's `std.math.big.int` vs hand-rolled limbs. Document in `docs/bignum-impl.md`
    - [x] 4.5.1b. `bignum` heap type defined; allocator wired through GC; `print-object` produces decimal output
    - [x] 4.5.1c. Bignum + bignum and bignum + fixnum addition, subtraction
    - [x] 4.5.1d. Bignum multiplication
    - [x] 4.5.1e. Bignum division: `floor`, `ceiling`, `truncate`, `round` (each returns quotient and remainder as multiple values)
    - [x] 4.5.1f. Bignum comparisons: `=`, `<`, `>`, `<=`, `>=` (mixed bignum/fixnum)
    - [x] 4.5.1g. Bit operations on bignums: `logand`, `logior`, `logxor`, `lognot`, `ash`, `integer-length`
  - [x] 4.5.2. Automatic promotion from fixnum on overflow in `+`, `-`, `*` (uses 4.5.1c–d). Verified: `(* most-positive-fixnum 2)` returns a bignum without crash
  - [x] 4.5.3. Integer division: `floor`, `ceiling`, `truncate`, `round` (with two return values)
  - [x] 4.5.4. Ratios as `(numerator . denominator)` reduced to lowest terms
  - [x] 4.5.5. Single-float and double-float (Zig's `f32`/`f64`) with shortest-round-trippable printing. Split into 4 milestones:
    - [x] 4.5.5a. Algorithm decision: `docs/float-printing.md` written choosing among Steele-White / Ryu / Grisu, with implementation effort, output quality, dependency cost compared. Sign-off required
    - [x] 4.5.5b. Basic float printing (any correct format, may produce too many digits): `(prin1 1.5)` produces `"1.5"`, `(prin1 1d0)` produces `"1.0d0"`. Pass: 50-value corpus formats without crash
    - [x] 4.5.5c. Shortest-round-trippable: `(read-from-string (prin1-to-string x)) = x` (bitwise) for the basic 50-value corpus
    - [x] 4.5.5d. Hard-case corpus: 1000 values including subnormals, denormals, smallest/largest representable, ±0.0, and values that historically expose Dragon4 bugs (`5e-324`, `2.2250738585072014e-308`, `1e23`). Round-trip bitwise for every value. NOT bail-able to `printf("%g", x)` — this corpus immediately catches it
  - [x] 4.5.6. Complex numbers including branch-cut compliance for `log`, `sqrt`, `asin`, `acos`, `atan`, `atanh`, `phase` per CLHS 12.1.5.3. Acceptance: `vendor/ansi-test/numbers/complex*.lsp` and `branch-cut*.lsp` ≥ 90% pass rate
  - [x] 4.5.7. Numeric contagion rules (integer + float → float)
  - [x] 4.5.8. `gcd`, `lcm`, `expt` (including edge cases: `(expt 0 0) => 1`, `(expt -2 1/2)` returns complex, `(expt 2 1000)` returns bignum), `isqrt`, `sqrt`, `log` (1-arg natural log; 2-arg arbitrary base; `(log 0)` signals `arithmetic-error`), `exp`, `sin`/`cos`/`tan`/`asin`/`acos`/`atan` (2-arg `atan` with proper quadrant handling), `sinh`/`cosh`/`tanh` and inverses. Acceptance: `vendor/ansi-test/numbers/` transcendental files (count, embed) ≥ 85% pass rate
  - [x] 4.5.9. `random` and `*random-state*`
- [x] 4.6. Characters
  - [x] 4.6.1. Character object distinct from fixnum
  - [x] 4.6.2. `char-code`, `code-char`, `char-name`, `name-char`
  - [x] 4.6.3. `alpha-char-p`, `alphanumericp`, `digit-char-p`, `upper-case-p`, `lower-case-p`
  - [x] 4.6.4. Full Unicode case mapping. Acceptance: 50 cases in `tests/lisp/unicode-cases.lisp` pass, MUST include: Turkish locale i/I/ı/İ pair behavior, German ß ↔ SS round-trip, Greek final sigma context (ς in word-final, σ elsewhere), ligatures (ﬃ → FFI), combining marks (composed vs decomposed equivalence), surrogate pair edge cases at the BMP boundary, and at least 5 cases from `SpecialCasing.txt` that Zig's stdlib doesn't handle (forces manual port of those rows). NOT bail-able to "ASCII + BMP" — the Turkish and ligature cases are required
  - [x] 4.6.5. Every Unicode character has its Unicode name for `char-name` and `name-char`, with spaces written as underscores, so `#\GREEK_SMALL_LETTER_LAMDA` reads. Acceptance: `(char-name (code-char 955))` returns `"GREEK_SMALL_LETTER_LAMDA"`, `name-char` of that name returns the character, and for every assigned code point `name-char` of its `char-name` returns it
- [x] 4.7. Pathnames and streams
  - [x] 4.7.1. `pathname` type with all six components (host/device/directory/name/type/version). Physical pathnames only at this phase — logical pathnames explicitly stubbed with a `feature-not-implemented` error and tracked as 4.7.9 below. NOT bail-able to "skip version" — the version component (`:newest`, `:wild`, integer) must round-trip through `make-pathname`/`pathname-version`
  - [x] 4.7.2. `make-pathname`, `merge-pathnames`, `namestring`, `parse-namestring`. `merge-pathnames` follows the "missing component" rules from CLHS 19.2.2.4 exactly. Acceptance: `vendor/ansi-test/pathnames/` pass rate ≥ 85% on the non-logical-pathname subset; specifically, all 18 `merge-pathnames*.lsp` test cases pass
  - [x] 4.7.3. Stream protocol: input, output, bidirectional, character vs binary
  - [x] 4.7.4. `open`, `close`, `with-open-file` with full option matrix. Split into 5 milestones:
    - [x] 4.7.4a. Basic `open`/`close` with `:direction :input` reading a file; `with-open-file` ensures close on normal exit AND on error. 4 cases
    - [x] 4.7.4b. `:direction` variants: `:input`, `:output`, `:io`, `:probe`. 4 cases (one per direction)
    - [x] 4.7.4c. `:if-exists` matrix: `:supersede`, `:append`, `:overwrite`, `:rename`, `:rename-and-delete`, `:error`, `:new-version`, `nil`. 8 cases
    - [x] 4.7.4d. `:if-does-not-exist` matrix: `:create`, `:error`, `nil`. 3 cases
    - [x] 4.7.4e. `:element-type` (`character`, `(unsigned-byte 8)`, `(signed-byte 16)`) and `:external-format` (`:utf-8`, `:latin-1`). 6 cases including byte-stream round-trip and UTF-8 round-trip
  - [x] 4.7.5. `read-char`, `peek-char`, `unread-char`, `write-char`
  - [x] 4.7.6. `read-line`, `write-line`, `write-string`
  - [x] 4.7.7. String streams: `with-input-from-string`, `with-output-to-string`
  - [x] 4.7.8. `*standard-input*`, `*standard-output*`, `*error-output*`, `*query-io*`, `*terminal-io*`
  - [x] 4.7.9. Logical pathnames. `logical-pathname-translations`, `translate-logical-pathname`, `load-logical-pathname-translations`. Acceptance: `vendor/ansi-test/pathnames/logical*.lsp` pass rate ≥ 80%. MUST land in Phase 4 — Phase 4 is incomplete until 4.7.9 is checked. NOT bail-able to "rarely used, defer to Phase 10"
  - [x] 4.7.10. `load` and `compile-file` read a source file in the `:external-format` they are given, as `open` does, instead of ignoring it. Acceptance: a Latin-1 source file holding a string with `é` loads and compiles with `:external-format :latin-1`, and the string has the character `é`
- [x] 4.8. Packages
  - [x] 4.8.1. `package` type
  - [x] 4.8.2. Standard packages: `COMMON-LISP` (`CL`), `COMMON-LISP-USER` (`CL-USER`), `KEYWORD`
  - [x] 4.8.3. `defpackage`, `make-package`, `delete-package`
  - [x] 4.8.4. `in-package`, `*package*`
  - [x] 4.8.5. Symbol movement and conflict resolution per CLHS 11.1.1.2.5. Split per operation:
    - [x] 4.8.5a. `export` — internal symbol becomes external; symbol becomes accessible to packages that `use` this one
    - [x] 4.8.5b. `import` (no conflict case) — symbol becomes internal in the package; multiple imports of the same symbol are no-ops
    - [x] 4.8.5c. `import` conflict detection — importing a symbol when a different symbol of the same name is accessible signals `package-error`. 3 cases
    - [x] 4.8.5d. `unintern` — basic case removes symbol from package
    - [x] 4.8.5e. `unintern` of a shadowing symbol triggers conflict re-check among used packages. 2 cases
    - [x] 4.8.5f. `shadow` — creates new internal symbol if none exists, marks existing symbol as shadowing
    - [x] 4.8.5g. `shadowing-import` — resolves conflicts silently by replacing the inherited symbol
    - [x] 4.8.5h. Use-package conflict at `use-package` time — two packages exporting same name signals `package-error`. 3 cases
    - [x] 4.8.5i. Integration: 15-case `tests/lisp/package-conflict-corpus.lisp` covering all the above interactions; cross-tested against SBCL
  - [x] 4.8.6. `use-package`, `unuse-package`
  - [x] 4.8.7. Symbol resolution: internal vs external, `pkg:sym` vs `pkg::sym`
  - [x] 4.8.8. `find-symbol`, `intern`, `find-package`
  - [x] 4.8.9. `do-symbols`, `do-external-symbols`, `do-all-symbols`
- [x] 4.9. Type system
  - [x] 4.9.1. `typep` and `subtypep`. Split:
    - [x] 4.9.1a. `typep` for atomic types: `null`, `cons`, `symbol`, `fixnum`, `bignum`, `integer`, `ratio`, `float`, `string`, `vector`, `array`, `hash-table`, `function`, `package`, `pathname`, `stream`, `character`, `t`, `nil`. One case per type
    - [x] 4.9.1b. `typep` for compound numeric types: `(integer 0 100)`, `(real * 1.0)`, `(unsigned-byte 8)`, `(signed-byte 16)`, `(mod N)`. 6 cases
    - [x] 4.9.1c. `typep` for compound combinators: `(or T T ...)`, `(and T T ...)`, `(not T)`, `(satisfies fn)`, `(member ...)`, `(eql x)`. 6 cases including nesting
    - [x] 4.9.1d. `typep` for `deftype`-defined types (composes recursively). 4 cases
    - [x] 4.9.1e. `typep` integration: `vendor/ansi-test/types-and-classes/typep*.lsp` ≥ 95%
    - [x] 4.9.1f. `subtypep` two-value return per CLHS 4.3.2. Atomic-type lattice (e.g. `(subtypep 'integer 'number) => (t t)`). 10 cases
    - [x] 4.9.1g. `subtypep` for compound numeric types (e.g. `(subtypep '(integer 0 5) '(integer 0 10))`). 8 cases
    - [x] 4.9.1h. `subtypep` for compound combinators (`or`/`and`/`not` interactions). 10 cases
    - [x] 4.9.1i. `subtypep` undecidable-case behavior: returns `(nil nil)` only where SBCL also does. Diff against SBCL on every `subtypep*.lsp` test
    - [x] 4.9.1j. `subtypep` integration: `subtypep*.lsp` pass rate ≥ 80%. NOT bail-able to "always returns (nil nil)" — the SBCL diff catches it
  - [x] 4.9.2. `deftype`
  - [x] 4.9.3. Type specifiers: atomic, compound (`(integer 0 100)`, `(or string null)`)
  - [x] 4.9.4. `check-type`, `coerce`
- [x] 4.10. Pretty printer
  - [x] 4.10.1. `pprint` writes to `*standard-output*` with `*print-pretty*` honored
  - [x] 4.10.2. `pprint-logical-block`, `pprint-newline`, `pprint-indent`, `pprint-fill`, `pprint-tab`
  - [x] 4.10.3. `*print-right-margin*` honored. Acceptance: 20-input corpus in `tests/lisp/pprint-corpus.lisp` MUST include: deeply-nested lists (depth ≥10), atoms wider than the right margin, mixed cons/vector/string in one form, recursive structures via `*print-circle*`, miser-mode triggers (forms too wide for right margin causing all-clauses-on-own-line). Output diffed against SBCL byte-for-byte
  - [x] 4.10.4. Pretty-print dispatch tables: `set-pprint-dispatch`, `copy-pprint-dispatch`

Exit criteria: numeric tower behaves correctly across type boundaries; symbols resolve through packages; can read and write text files.

ansi-test slice: `strings.lsp`, `arrays.lsp`, `hash-tables.lsp`, `numbers.lsp`, `characters.lsp`, `packages.lsp`, `pathnames.lsp`, `streams.lsp`, `types-and-class.lsp`

---

Phase 5: Garbage Collector

Replace the arena with a real GC. Until this phase, long-running programs leak.

- [x] 5.1. Mark-and-sweep baseline
  - [x] 5.1.1. Mark bit added to `HeapObject` header (1 bit reserved in flags)
  - [x] 5.1.2. Free list. Split:
    - [x] 5.1.2a. Single global free list (simplest). Allocation pops from head; deallocation pushes to head
    - [x] 5.1.2b. Free-list integrity test: 10000 alloc/free cycles, assert no double-free, no corruption (`tests/lisp/freelist-stress.lisp`)
    - [x] 5.1.2c. Free list per size class (4 classes: 16/32/64/128 bytes). Larger requests go to a generic block allocator
    - [x] 5.1.2d. Per-size-class fragmentation test: 1000 allocs of each class, free half, allocs of same class succeed without growing heap
  - [x] 5.1.3. Mark phase. Split:
    - [x] 5.1.3a. Mark a single object: set its mark bit. Test: mark a cons, verify bit is set
    - [x] 5.1.3b. Recursive mark for cons cells (car + cdr). Test: mark root of 100-cell list, verify all cells marked
    - [x] 5.1.3c. Type-dispatch in mark: extend to symbol (value/function/plist), string (no children), vector (each element), hash-table (each k/v)
    - [x] 5.1.3d. Convert recursive mark to worklist (avoid Zig stack overflow on deep structures). Test: mark a 1M-cell list without crash
  - [x] 5.1.4. Sweep phase: reclaim unmarked AND coalesce adjacent free blocks. Acceptance: `tests/lisp/gc-fragmentation.lisp` allocates 10000 cells of varying sizes, frees alternate cells (creating worst-case fragmentation), runs GC. After GC, `(room)` reports free-block count ≤ `(/ allocated-count 100)` — i.e. ≥99% of adjacent free blocks merged. NOT bail-able to "size classes hide fragmentation"
  - [x] 5.1.5. Trigger heuristic: GC when allocated bytes since last GC > threshold
- [x] 5.2. Root scanning
  - [x] 5.2.1. Symbol table (every interned symbol's value/function cells)
  - [x] 5.2.2. Global environment frames
  - [x] 5.2.3. Active call stack — Lisp frames maintained explicitly (not Zig stack)
  - [x] 5.2.4. `*` `**` `***` and other REPL state
  - [x] 5.2.5. Open streams
  - [x] 5.2.6. Pinned objects (for FFI)
- [x] 5.3. Stack discipline
  - [x] 5.3.1. Lisp call stack as an explicit growable array of `Value`
  - [x] 5.3.2. Helper: "shadow stack" pattern for any Zig function holding live `Value`s during a possible GC
  - [x] 5.3.3. No Zig function holds a raw `*Cons` (or any heap pointer) across a possible-GC point. Enforced mechanically: every allocation function increments a generation counter; in `Debug` builds, every dereference of a held heap pointer checks the counter and aborts if it changed across an allocation. CI runs the full test suite under `Debug` so violations break the build. NOT bail-able to "I read the code carefully" — the runtime check is required
- [x] 5.4. Write barrier scaffolding
  - [x] 5.4.1. Centralize all heap mutation through `setCar`, `setCdr`, `setSlot`
  - [x] 5.4.2. Barrier is a no-op now; in place for generational upgrade
- [x] 5.5. Generational follow-up
  - [x] 5.5.1. Two generations: nursery + tenured
  - [x] 5.5.2. Bump-pointer allocation in the nursery — verified via `(loop repeat 1000000 do (cons nil nil))` showing nursery growth in `(room)` with no tenured promotion until first GC
  - [x] 5.5.3. Minor GC: copy survivors to tenured. Split into 4 milestones:
    - [x] 5.5.3a-i. Copy phase for cons cells only: scan roots, copy reachable nursery cons to tenured, install forwarding pointer in old location. `tests/lisp/gc-copy-cons.lisp` — allocate 100 cons in nursery, force minor GC, all 100 accessible and now in tenured
    - [x] 5.5.3a-ii. Forwarding-pointer follow during copy: a cons whose `car` points to an already-copied object uses the forwarding pointer (not a stale nursery address). Test: build a graph with shared substructure, copy, assert sharing preserved
    - [x] 5.5.3a-iii. Extend copy to all heap types (symbol, string, vector, hash-table, function). One sub-test per type
    - [x] 5.5.3a-iv. Update all roots after copy (symbol table, env frames, REPL state) to point at new locations. Test: a global variable bound to a nursery cons points to the tenured copy after GC
    - [x] 5.5.3b. Trigger heuristic: minor GC auto-fires when nursery exceeds 1MB. `(loop for i below 200000 do (cons nil nil))` shows nursery peak ≤ 1.05MB (trigger fires within 5% of threshold)
    - [x] 5.5.3c. Long-running stress: `(loop repeat 100000000 do (cons nil nil))` retaining every 1000th cell completes without OOM; tenured grows linearly with retained count
    - [x] 5.5.3d. Pause time: minor GC pause ≤ 5% of total mutator time over a 60-second run on the CI Linux runner (specs in `docs/perf-baseline.md`)
  - [x] 5.5.4. Card table populated by the write barrier. Split into 4 milestones:
    - [x] 5.5.4a. Write-barrier wired through 5.4.1's centralized mutation points: every `setCar`/`setCdr`/`setSlot` that creates an old→young pointer marks the corresponding card. NOT bail-able to "barrier off in production"
    - [x] 5.5.4b. Card scan: minor GC scans dirty cards in tenured BEFORE scanning roots. `tests/lisp/card-scan.lisp` manually creates an old→young pointer, forces minor GC, verifies the young object survives (would be lost without card scan)
    - [x] 5.5.4c. Fuzz verification: 100k random mutations seeded such that ≥10% create cross-generation pointers (fuzz harness asserts this via counter — if not, fuzzer bug). Full-scan of tenured then asserts every cross-gen pointer's card is marked
    - [x] 5.5.4d. Performance: cl-bench `boyer` regression ≤ 5% vs. non-generational baseline (numbers committed to `docs/perf-baseline.md`)
  - [x] 5.5.5. Major GC fallback (mark-sweep over tenured) — triggered when tenured exceeds 4× post-major size; verified by forcing repeated minor GCs and observing eventual major
- [x] 5.6. Introspection and tuning
  - [x] 5.6.1. `room` built-in
  - [x] 5.6.2. `(gc)` to force a collection
  - [x] 5.6.3. `*gc-verbose*`, `*gc-trigger*`
  - [x] 5.6.4. Stats: bytes allocated, GC time, pause histogram
  - [x] 5.6.5. `ext:weak-pointer` per CMUCL convention. `(make-weak-pointer obj)` returns a weak-pointer; `(weak-pointer-value wp)` returns `(values obj t)` if `obj` is still live, `(values nil nil)` if collected. Acceptance: `tests/lisp/weak-pointer.lisp` — create weak-pointer to a fresh cons, drop strong references, force GC, `weak-pointer-value` returns `(nil nil)`; with strong reference retained, value persists across 10 forced GC cycles
  - [x] 5.6.6. A heap size limit set with a `--heap-size` command-line option, with a default below the machine's memory. When a collection cannot get the heap under the limit, zisp signals `storage-condition` instead of asking the operating system for more. Acceptance: `zisp --heap-size 64MB` running a loop that keeps every cons it makes signals `storage-condition`, a handler catches it, and the process's peak memory stays under 128MB
- [x] 5.7. Finalization
  - [x] 5.7.1. Finalizer registration on heap objects
  - [x] 5.7.2. Finalizers run after GC completes, in a state where allocation is permitted (i.e. on the mutator thread, not inside the collector). Re-entrancy: a finalizer that allocates and triggers another GC must not re-enter the finalizer queue for entries currently being processed; pending finalizers from the inner GC are added to the back of the queue and run after the current pass completes. Acceptance: `tests/lisp/finalizer-recursion.lisp` runs 1000 cycles of allocate-with-finalizer-that-allocates without crash, deadlock, or skipped finalizers; finalizer count exactly matches expected

Exit criteria: ansi-test suite runs to completion without OOM; `cl-bench` runs and produces numbers.

---

Phase 6: Condition System

Common Lisp's condition system is more powerful than exceptions in most languages and is depended on by large parts of the standard library.

- [x] 6.1. Conditions as classes
  - [x] 6.1.1. `define-condition`. Bootstrap plan documented in `docs/condition-bootstrap.md` BEFORE implementation (covers: minimal class layout, slot model, what 7.4.7 will rip out). Acceptance: doc reviewed; minimal class system has a single source file `src/runtime/proto_class.zig` named so it's grep-able for 7.4.7's deletion
  - [x] 6.1.2. Standard hierarchy: `condition`, `serious-condition`, `error`, `warning`, `simple-condition`, `simple-error`, `simple-warning`, `type-error`, `program-error`, `control-error`, `arithmetic-error`, `division-by-zero`, `floating-point-overflow`, `floating-point-underflow`, `cell-error`, `unbound-variable`, `undefined-function`, `unbound-slot`, `package-error`, `stream-error`, `end-of-file`, `file-error`, `parse-error`, `reader-error`, `print-not-readable`, `storage-condition`
  - [x] 6.1.3. `make-condition`
  - [x] 6.1.4. Condition slot access via standard CLOS-style accessors
- [x] 6.2. Signaling
  - [x] 6.2.1. `signal`, `error`, `cerror`, `warn`
  - [x] 6.2.2. `*break-on-signals*`
  - [x] 6.2.3. Type-coercion: `(error "msg ~A" x)` → `simple-error`
  - [x] 6.2.4. Condition designators (symbol, condition, format string)
- [x] 6.3. Handling
  - [x] 6.3.1. `handler-case` (unwinding)
  - [x] 6.3.2. `handler-bind` (non-unwinding)
  - [x] 6.3.3. `ignore-errors`
  - [x] 6.3.4. Handler search walks dynamically-bound handler stack: most-recently-bound matching handler fires first; `handler-bind` handlers can decline (return normally) and search continues to outer handlers; `handler-case` handlers always unwind. Acceptance: 10 cases in `tests/lisp/handler-search.lisp` covering: nested `handler-bind` with mixed condition types, `handler-bind` declining and falling through to outer handler, mixed `handler-bind`/`handler-case` nesting, handler that signals a different condition (must search from where it was bound, not from the original signal site)
- [x] 6.4. Restarts (split per facility)
  - [x] 6.4.1a. `restart-bind` (non-unwinding) — establishes named restarts available via `find-restart`/`invoke-restart`. 3 cases
  - [x] 6.4.1b. `restart-case` (unwinding) — clauses with bodies; `invoke-restart` unwinds to the matching clause and runs its body. 4 cases
  - [x] 6.4.1c. `restart-case` clause options: `:report`, `:test`, `:interactive`. 3 cases
  - [x] 6.4.2a. `invoke-restart` by name and by restart-object. 2 cases
  - [x] 6.4.2b. `invoke-restart-interactively` calls the `:interactive` function for arguments. 2 cases
  - [x] 6.4.3. `find-restart`, `compute-restarts` — return all visible restarts; filtering by condition deferred to 6.4.5
  - [x] 6.4.4a. Standard restart `abort` — always available, signals `control-error` if invoked when no abort point exists
  - [x] 6.4.4b. Standard restart `continue` — `cerror` establishes; `(continue)` is the convenience function
  - [x] 6.4.4c. Standard restart `muffle-warning` — `warn` establishes; suppresses the warning print
  - [x] 6.4.4d. Standard restarts `store-value`, `use-value` — establishment by `signal`/`error`; differ in whether the value is stored back at the source or just used
  - [x] 6.4.5. `with-condition-restarts` associates a restart set with a specific condition object so `compute-restarts` can filter by condition. Acceptance: 5 cases in `tests/lisp/with-condition-restarts.lisp` — establish 3 restarts under `with-condition-restarts` for condition A, signal A and B; `compute-restarts` for A returns the associated subset; for B returns only the unassociated restarts; restarts established outside `with-condition-restarts` are visible to all conditions
- [x] 6.5. Debugger
  - [x] 6.5.1. `*debugger-hook*`
  - [x] 6.5.2. Default debugger. Split into 6 milestones:
    - [x] 6.5.2a. Debugger entry banner: prints condition report (via `format`; `print-object` once 7.5.1 lands), lists numbered restarts with their reports, prompts `Debug>`. `tests/lisp/debugger-banner.lisp` asserts exact output for 3 conditions
    - [x] 6.5.2b. Integer input selects restart by index. 1 scripted session
    - [x] 6.5.2c. Lisp-form input is evaluated in the broken environment (lexical bindings of error site available). 2 scripted sessions including form that references a let-bound variable from the error site
    - [x] 6.5.2d. Nested debugger entry: form evaluation that triggers another error opens an inner debugger; `abort` returns to outer. 1 scripted session
    - [x] 6.5.2e. `:r NAME` selects restart by name match; `invoke-restart-interactively` prompts for arguments. 2 scripted sessions
    - [x] 6.5.2f. Edge cases: condition with no restarts allows only form evaluation; `abort` at top-level returns to REPL or exits per CLI flags. 2 scripted sessions
  - [x] 6.5.3. Backtrace produces every active Lisp frame (function name + source position, plus argument values). For frames inside macroexpanded code, the source position reported is the user's call-site (the invariant established in 3.1.6). Native code frames are added in Phase 9; the backtrace protocol is wired now and Phase 9 fills in additional information without changing the contract. Acceptance: (a) `tests/lisp/backtrace-corpus.lisp` has 10 cases — each provokes an error N levels deep into a recursion (N from 1 to 10), captures `(*debugger-hook*)` invocation, asserts the backtrace lists exactly N frames with correct names and source positions. (b) `tests/lisp/backtrace-macroexpand.lisp` has 5 cases where the error originates inside a macro expansion (using macros from 3.1.6's corpus); the backtrace reports the user's call-site position, not the macro body's. NOT bail-able to "current frame only" or to "ignore macroexpansion" — both checks are required
  - [x] 6.5.4. `(break "msg" args)` enters the debugger with a continuable `simple-condition` of type `break`; the `continue` restart returns from the call. Acceptance: `(let ((x 0)) (break "test") x)` enters debugger, on `continue` returns `0`; `break` from inside a `handler-bind` for `condition` does NOT invoke the handler (break conditions explicitly bypass condition handlers per CLHS 25.1.7)
  - [x] 6.5.5. `(backtrace)` called at the REPL's `Debug>` prompt lists every frame active when the error was signaled, including functions defined at the REPL and in a loaded file. Acceptance: after `(defun inner (x) (car x))`, `(defun outer () (inner 5))` and `(outer)` at the REPL, `(backtrace)` at `Debug>` lists INNER with argument 5 and OUTER, and the same holds when the definitions and call come from `load`
  - [x] 6.5.6. The debugger takes commands at `Debug>`: `:help` lists the commands, `:backtrace` prints the frames one per line with their source positions, `:frame N` selects a frame and `:locals` prints its variables, `:source` prints the selected frame's source form, and `:abort` and `:continue` invoke those restarts. Acceptance: a scripted session runs each command after an error two calls deep and matches the expected output, and `:abort` returns to the `*` prompt
  - [x] 6.5.7. `step` evaluates its form one call at a time: before each call it prints the form and waits at a `Step>` prompt for `:step` (go into the call), `:next` (run the call and stop after it), `:out` (finish the current function), and `:continue` (run to the end). Acceptance: a scripted session steps through `(+ (sq 2) 1)` with each command and matches the expected output, and `step` returns 5
  - [x] 6.5.8. `inspect` is interactive: it prints the object's parts numbered, a number selects a part and inspects it, `:up` goes back to the previous object, and `:quit` returns. Acceptance: a scripted session inspects a list, a structure, a CLOS instance and a hash table, selects a part of each and goes back, and matches the expected output
- [x] 6.6. Unwinding
  - [x] 6.6.1. `unwind-protect` runs cleanup on every non-local exit. Split into 5 milestones (each adds cases to `tests/lisp/unwind-protect-corpus.lisp`):
    - [x] 6.6.1a. Normal exit + signaled error — cleanup runs in both. 4 cases
    - [x] 6.6.1b. `throw` past 3+ frames; `return-from` past nested unwind-protects; `go` to outer `tagbody`. 6 cases
    - [x] 6.6.1c. `abort` restart through nested handlers. 3 cases
    - [x] 6.6.1d. Error during cleanup itself; `throw` during cleanup. 4 cases (subtle: subsequent cleanups must still fire)
    - [x] 6.6.1e. Each case asserts exact cleanup ordering and final return state, diffed against SBCL. 3 additional adversarial cases (cleanup forms with side effects observable across exit paths)
  - [x] 6.6.2. Cleanup order: cleanups fire in REVERSE order of unwind-protect frame entry; error during one cleanup does NOT prevent later cleanups from running. Verified by case set in 6.6.1d

Exit criteria: restartable errors work end-to-end from the REPL; can recover from `unbound-variable` by entering a value.

ansi-test slice: `conditions.lsp`

---

Phase 7: CLOS

The Common Lisp Object System. Large, but mostly implementable in Lisp once the metaobject hooks exist.

- [x] 7.1. Classes
  - [x] 7.1.1. `defclass`
  - [x] 7.1.2. Slot specifications (one session per option):
    - [x] 7.1.2a. `:initform` — default value evaluated when slot needs initialization
    - [x] 7.1.2b. `:initarg` — keyword binding for `make-instance`
    - [x] 7.1.2c. `:accessor` — generates both reader and writer generic functions
    - [x] 7.1.2d. `:reader` and `:writer` — separate generation
    - [x] 7.1.2e. `:allocation :class` — slot shared across all instances of the class
    - [x] 7.1.2f. `:type` — slot writes assert type at `(safety > 0)`
    - [x] 7.1.2g. `:documentation` — string accessible via `documentation`
    - [x] 7.1.2h. Slot inheritance: combined slot definition merges options from each class in the MRO per AMOP. 4 cases
  - [x] 7.1.3. `make-instance`, `initialize-instance`, `shared-initialize`, `reinitialize-instance`. Protocol ordering (per AMOP): `make-instance` → `allocate-instance` → `initialize-instance` (which in standard method calls `shared-initialize` with `t` for slot-names). `:before`/`:after` methods on `initialize-instance` and `shared-initialize` interleave correctly across the inheritance chain (most-specific `:before` first, least-specific `:after` last, around the primary chain). Acceptance: `tests/lisp/init-protocol.lisp` has 12 cases — each defines a class hierarchy with `:before`/`:after` methods on both `initialize-instance` and `shared-initialize` that record the call sequence into a list; asserted call sequence is `equal` to SBCL's
  - [x] 7.1.4. `slot-value`, `(setf slot-value)`, `slot-boundp`, `slot-makunbound`
  - [x] 7.1.5. `with-slots`, `with-accessors`
  - [x] 7.1.6. Class redefinition with `update-instance-for-redefined-class`. Split into 4 milestones:
    - [x] 7.1.6a. Lazy detection: redefining a class via `defclass` marks existing instances obsolete WITHOUT touching them. Next slot access triggers `update-instance-for-redefined-class`. `tests/lisp/class-redef-lazy.lisp` — redefine, sleep 100ms, access slot, verify protocol fires
    - [x] 7.1.6b. Slot migrations — add slot (initform fires), remove slot (value passed to user method), retain slot (value preserved). 3 cases
    - [x] 7.1.6c. User method using removed-slot values to populate new slots (migration pattern). 2 cases including a rename
    - [x] 7.1.6d. Edge cases: change slot type (existing value violates new type → initform), redefine superclass list, multiple successive redefinitions on the same instance, redefine-then-`change-class` interaction. 4 cases
  - [x] 7.1.7. `change-class` and `update-instance-for-different-class` — lazy migration: redefining a class doesn't touch existing instances until next access; `change-class` migrates slots correctly. Acceptance: 10 specific test cases in `tests/lisp/clos-redef.lisp` pass, including: shared-slot retention, slot-type widening, slot deletion
- [x] 7.2. Generic functions and methods
  - [x] 7.2.1. `defgeneric`
  - [x] 7.2.2. `defmethod` with required and `&optional`/`&rest`/`&key` parameters
  - [x] 7.2.3. Specialization on classes and on `eql` specializers
  - [x] 7.2.4. Method combination — standard (`:before`, `:after`, `:around`, primary). Acceptance: a generic function with 2 `:before`, 2 `:after`, 2 `:around`, and 3 primary methods executes in correct order (test asserts the exact trace)
  - [x] 7.2.5. Built-in method combinations: `+`, `and`, `or`, `list`, `append`, `nconc`, `min`, `max`, `progn`, `standard`. Acceptance: each combination has a 3-method test that asserts the combined return value
  - [x] 7.2.6. `define-method-combination` short form — `(define-method-combination my-and :identity-with-one-argument t)` works with 4+ methods
  - [x] 7.2.7. `define-method-combination` long form. Split into 4 milestones (this is THE bullet historically stopped at — no excuses, no "would you like to work on something else?"):
    - [x] 7.2.7a. Parse the long-form syntax `(define-method-combination name lambda-list method-group-spec* options* body)`. `tests/lisp/dmc-parse.lisp` has 5 cases asserting the parsed AST matches expected
    - [x] 7.2.7b. Method qualification matching: given a list of methods and a method-group-spec `(group-name pattern* options)`, correctly assign each method to a group OR signal `invalid-method-error`. 5 test cases including: simple qualifier match, predicate match, `*` wildcard, multi-qualifier match, no-match-error
    - [x] 7.2.7c. Effective method body synthesis: substitute `call-method`/`make-method` bindings into the body and produce the effective method form. 4 test cases including a method combination that calls each group in non-default order
    - [x] 7.2.7d. Full integration: `vendor/ansi-test/objects/define-method-combination*.lsp` ≥ 95% pass rate
  - [x] 7.2.8. `call-next-method`, `next-method-p` — including `call-next-method` with new arguments
- [x] 7.3. Class precedence
  - [x] 7.3.1. Multiple inheritance
  - [x] 7.3.2. C3 linearization for class precedence list. Inconsistent hierarchies (no valid linearization exists) MUST signal `error` at `defclass` time — silently producing a wrong order is the failure mode to prevent. Acceptance: 5 cases in `tests/lisp/c3-corpus.lisp` covering: diamond inheritance, multiple-inheritance ordering preservation, the canonical inconsistent hierarchy from the C3 paper (must error), depth-first-but-monotonic edge case, MRO across 5+ levels
  - [x] 7.3.3. `class-precedence-list` reflection
- [x] 7.4. Metaobject Protocol (AMOP subset)
  - [x] 7.4.1. `class-of`, `find-class`, `(setf find-class)`
  - [x] 7.4.2. `standard-class`, `standard-object`, `standard-generic-function`, `standard-method`
  - [x] 7.4.3. `compute-applicable-methods`. Split:
    - [x] 7.4.3a. Filter methods whose specializers match the call's argument classes (using class precedence list). 4 cases
    - [x] 7.4.3b. Sort applicable methods by specificity per AMOP (left-to-right argument-position priority, then class precedence). 4 cases
    - [x] 7.4.3c. `eql` specializers participate in matching and are most-specific. 3 cases
    - [x] 7.4.3d. Verified with user-defined `:method-class` returning a custom subclass (proves the mechanism is overridable, not hard-coded). 1 case
  - [x] 7.4.4. `compute-effective-method` — verified by a user-defined method combination producing correct effective methods for 3+ method definitions. The `:around` method MUST transform the inner result (e.g. wrap in `(list :around-result ...)`) — a no-op `:around` would pass a sloppy implementation, so the transformation is the assertion
  - [x] 7.4.5. `slot-definition` introspection per AMOP. MUST expose: `slot-definition-name`, `slot-definition-type`, `slot-definition-allocation`, `slot-definition-initargs`, `slot-definition-initform`, `slot-definition-initfunction`, `slot-definition-readers`, `slot-definition-writers`. `class-slots` returns effective slot definitions; `class-direct-slots` returns direct (per-class) ones. Acceptance: 6 cases in `tests/lisp/slot-introspection.lisp` defining classes that exercise each accessor with non-default values; introspection results match the source declaration
  - [x] 7.4.6. `validate-superclass` controls valid metaclass combinations. Default: `standard-class` permits only `standard-class`/`standard-object` superclasses. Acceptance: 3 cases in `tests/lisp/validate-superclass.lisp`: (a) defining a class with a metaclass-incompatible superclass signals `error` at `defclass` time, (b) a user metaclass with an explicit `validate-superclass` method allows the combination, (c) the error message names which superclass failed validation
  - [x] 7.4.7. Phase 6's hand-rolled condition class system is **deleted** here; conditions are real CLOS instances. Acceptance: `grep -r "minimal-condition-class" src/` returns nothing; all `conditions/` ansi-test still passes
- [x] 7.5. `print-object`, `describe-object`
  - [x] 7.5.1. `print-object` as the universal printer hook. The Phase 1 printer is rewritten to dispatch through `print-object` for ALL recursive printing — top-level, nested in lists, nested in vectors, nested as slot values of other instances, inside `format` `~A`/`~S` directives. Acceptance: defining `(defmethod print-object ((x my-class) stream) (format stream "<MY ~A>" (slot-value x 'name)))` causes that method to fire in all 5 contexts; `tests/lisp/print-object-dispatch.lisp` asserts the literal output for each. NOT bail-able to "top-level dispatch only" — the recursive contexts are the test
  - [x] 7.5.2. `describe`, `describe-object`
  - [x] 7.5.3. `describe` of a structure instance lists each slot with its value, as it does for a CLOS instance. Acceptance: `(describe (make-s :a 1))` after `(defstruct s a)` prints a line with `A` and `1`
- [x] 7.6. Loading libraries with ASDF and Quicklisp
  - [x] 7.6.1. A function returns the value of an environment variable, or NIL when it is unset. Acceptance: a test run with a variable set reads its value, and reads NIL for an unset one
  - [x] 7.6.2. A function runs another program with arguments, waits for it, and returns its exit code, with its output available as a string or a stream. Acceptance: running `/bin/echo` with the argument `hi` returns exit code 0 and the output `hi` followed by a newline, and a program that exits with 3 returns 3
  - [x] 7.6.3. UIOP has zisp support for the functions it implements per implementation (environment variables, running programs, command-line arguments, quitting, directory listing). Acceptance: the UIOP tests in ASDF's repository pass under zisp
    - [x] 7.6.3.1. UIOP's synchronous functions work under zisp: environment variables, `run-program`, command-line arguments, quitting and directory listing, from a copy of ASDF in `vendor/asdf`. Acceptance: `tests/run-uiop-tests.sh` passes `test-utilities.script` and `test-run-program.script`
    - [x] 7.6.3.2. UIOP's `launch-program` works under zisp: a process started without waiting, its input, output and error output as streams, its status, waiting for it and terminating it. Acceptance: `test-run-program-unix.script`, with zisp added to the implementations it runs on, passes under `tests/run-uiop-tests.sh`
  - [x] 7.6.4. `(require "asdf")` loads ASDF, and `asdf:load-system` loads a system defined with `defsystem`. Acceptance: a test system of three files, one depending on the other two, loads in dependency order and its function returns the value shown
  - [x] 7.6.5. Quicklisp installs from `quicklisp.lisp` and `(ql:quickload "alexandria")` loads alexandria. Acceptance: in a fresh zisp, the install and the quickload finish without an error and `(alexandria:flatten '((1 2) (3)))` returns `(1 2 3)`
  - [x] 7.6.6. alexandria's own test suite passes under zisp. Acceptance: every test in alexandria's suite passes, run from a copy of alexandria in `vendor/`

Exit criteria: can load a non-trivial CLOS-using library from Quicklisp (e.g. `alexandria`).

ansi-test slice: `objects.lsp`

---

Phase 8: LOOP and Heavy Iteration

`LOOP` is its own sub-language and gets its own phase.

- [x] 8.1. Loop facility — done means: `vendor/ansi-test/iteration/loop*.lsp` pass rate ≥ 95% AND a 200-form corpus from "Practical Common Lisp" + CLHS section 6 expands identically to SBCL (`tests/lisp/loop-corpus.lisp`)
  - [x] 8.1.1. `loop` macro — simple form (body repeated forever)
  - [x] 8.1.2. Iteration clauses — one session each:
    - [x] 8.1.2a. `for ... in` (list elements) and `for ... on` (cdr-walk)
    - [x] 8.1.2b. `for ... = ... then ...` (assignment with optional step form)
    - [x] 8.1.2c. `for ... from ... to ... by ...` (numeric, including `downto`, `below`, `above`)
    - [x] 8.1.2d. `for ... across` (vector elements)
    - [x] 8.1.2e. `for ... being the hash-keys/hash-values [using ...]`
    - [x] 8.1.2f. `for ... being the symbols/external-symbols/present-symbols [of package]`
    - [x] 8.1.2g. Multiple parallel `for` clauses (terminate when any source exhausts)
  - [x] 8.1.3. Termination — one session each:
    - [x] 8.1.3a. `while`, `until`
    - [x] 8.1.3b. `repeat N`
    - [x] 8.1.3c. `always`, `never`, `thereis` (boolean accumulators that double as terminators)
  - [x] 8.1.4. Accumulation — one session each:
    - [x] 8.1.4a. `collect`, `collecting` (and the `appending` family: `append`, `nconc`)
    - [x] 8.1.4b. `count`, `counting`
    - [x] 8.1.4c. `sum`, `summing`
    - [x] 8.1.4d. `maximize`, `minimize` (require at least one value or return NIL — verify spec behavior)
  - [x] 8.1.5. `into` accumulators with explicit interaction tests: `collect ... into x` + `count ... into y` + `finally (return (list x y))`
  - [x] 8.1.6. `with` for local bindings (parallel and sequential)
  - [x] 8.1.7. `initially`, `finally` (multiple of each, ordering matters)
  - [x] 8.1.8. `if`/`when`/`unless`/`else`/`end` clauses — nested conditionals with `and`/`it` references
  - [x] 8.1.9. `named` loops with `return-from`
  - [x] 8.1.10. Type declarations: `for x fixnum ...` actually inform compilation (Phase 9)
- [x] 8.2. Other iteration
  - [x] 8.2.1. `do`, `do*` with multiple stepped variables, end-test, result form, body. `do` evaluates step forms in PARALLEL (all step forms reference the old values); `do*` evaluates SEQUENTIALLY (each step form sees prior steps' new values). Acceptance: 8 cases in `tests/lisp/do-corpus.lisp` distinguishing parallel-vs-sequential semantics — including `(do ((a 1) (b a)) ...)` failing in `do` (unbound `a` in `b`'s init context per spec) but working in `do*`
  - [x] 8.2.2. `dolist`, `dotimes` — including optional result form, `return`/`return-from` to exit early, the variable being bound to NIL after normal completion (per spec). Acceptance: `vendor/ansi-test/iteration/do*.lsp` and `dolist*.lsp` pass rate ≥ 95%
  - [x] 8.2.3. `dohash` helper (zisp extension, wraps `maphash` with the `dolist`-style binding form)
- [x] 8.3. Loop testing
  - [x] 8.3.1. Cross-test loop expansions against SBCL on a fixed corpus

ansi-test slice: `loop.lsp`, `iteration.lsp`

---

Phase 9: Compilation

Move beyond tree-walking. This is where Zig's strengths really show.

- [x] 9.1. Bytecode VM (intermediate step)
  - [x] 9.1.1. Instruction set design (`docs/bytecode.md`)
  - [x] 9.1.2. Compiler from Lisp AST to bytecode — one session per form type:
    - [x] 9.1.2a. Self-evaluating forms (constants pushed via `LOAD_CONST`)
    - [x] 9.1.2b. Variable references (`LOAD_LOCAL` for lexical, `LOAD_GLOBAL` for special)
    - [x] 9.1.2c. Function calls (`CALL` with arity)
    - [x] 9.1.2d. `if`, `progn`
    - [x] 9.1.2e. `setq` (`STORE_LOCAL`/`STORE_GLOBAL`)
    - [x] 9.1.2f. `let`, `let*` (frame allocation + binding emit)
    - [x] 9.1.2g. `lambda` (emit child function, `MAKE_CLOSURE` op capturing locals)
    - [x] 9.1.2h. `block`/`return-from` (emit catch-tag and matching unwind)
    - [x] 9.1.2i. `tagbody`/`go` (emit jump targets and indirect jump table)
    - [x] 9.1.2j. `catch`/`throw` (dynamic catch frames)
    - [x] 9.1.2k. `unwind-protect` (cleanup-frame emit)
    - [x] 9.1.2l. Multiple values (`VALUES`/`MV_BIND` ops)
  - [x] 9.1.3. Stack-based VM in Zig — one session per concern:
    - [x] 9.1.3a. Operand stack as growable array of `Value`; basic push/pop ops work
    - [x] 9.1.3b. Frame stack: each call frame holds locals + return PC + parent frame
    - [x] 9.1.3c. Main dispatch loop with all ops from 9.1.2 implemented
    - [x] 9.1.3d. Exception unwinding integrated with `throw`/`return-from`/`go`
    - [x] 9.1.3e. Interpreter benchmark vs. Phase 2 tree-walker: ≥ 3× faster on `(loop for i from 0 to 1000000 sum i)`
  - [x] 9.1.4. Constant pool PER COMPILED FUNCTION (not shared across functions or across files — enables function-level unloading). Constants deduplicated WITHIN a function (`'(1 2 3)` appearing twice in one function references one pool entry); NOT deduplicated across functions. Acceptance: `(disassemble #'fn)` output includes a `Constants:` section listing pool entries; `tests/lisp/const-pool.lisp` defines two functions both using `'(1 2 3)`, verifies via the `disassemble` output that each function carries its own pool entry (not a shared reference) — comparing object identity of the listed constants
  - [x] 9.1.5. Closure representation in bytecode. Closed-over bindings are MUTABLE (`(setq x ...)` inside a closure modifies the captured cell, visible to other closures over the same binding). Captured bindings outlive their lexical scope (heap-allocated when captured). Acceptance: `(let ((x 0)) (defun get-x () x) (defun inc-x () (incf x)))` then `(inc-x) (inc-x) (get-x)` returns `2`; same test re-run after `compile-file` still returns `2`; nested closures sharing a binding all see updates
  - [x] 9.1.6. Inline caches for global function lookup with three states: monomorphic (single target), polymorphic (up to 4 targets), megamorphic (fall back to global hash table). Cache invalidated on `(setf (symbol-function ...))` and on `fmakunbound`. Acceptance: (a) monomorphic counter — 1M-call hot loop with one target shows ≥99% mono-hit rate; (b) polymorphic counter — `tests/lisp/inline-cache.lisp` exercises a 3-target call site, the polymorphic-dispatch counter increments exactly N times for an N-iteration loop (proves each call took the polymorphic path, not megamorphic fallback); (c) megamorphic transition — a 5-target call site causes the cache to transition into megamorphic state on the 5th distinct target (verified by state-transition counter); (d) `(redefine-fn-then-call)` invalidates correctly. NOT bail-able to "monomorphic only" — the polymorphic AND megamorphic counters are required
  - [x] 9.1.7. Dispatch loop. First implement plain `switch`. Then: benchmark switch vs. inline-threaded vs. tail-call-threaded on `cl-bench` interpreter loops. Acceptance: chosen technique documented in `docs/bytecode.md` with measured numbers
- [x] 9.2. Native codegen
  - [x] 9.2.1. Backend decision: `docs/codegen-backend.md` written BEFORE any code. Doc compares LLVM-via-`zig cc` / Cranelift / hand-rolled on five axes (implementation effort, output quality on cl-bench arithmetic, dependency cost, debug-info support, build-time impact). Recommendation made with explicit tradeoffs. User signs off (checkbox in the doc). NOT bail-able: "let the user decide" without first producing the comparison is the historic stall here
  - [x] 9.2.2. IR design — SSA over Lisp values, documented in `docs/codegen-ir.md`. Doc MUST cover: every IR op listed with operand/result types; value representation (boxed vs unboxed, when types are tracked); control-flow representation (basic blocks, phi nodes); the IR-to-bytecode lowering pass with one section per IR op showing target bytecode; one example function compiled end-to-end from Lisp source through IR through bytecode through native code. NOT bail-able to "high-level overview"
  - [x] 9.2.3. Type inference. Acceptance: 6 cases in `tests/lisp/type-inference.lisp` showing unboxed code in `disassemble` for: (a) `(the fixnum (+ x 1))`, (b) `(declare (type single-float x))` then float math, (c) `(let ((y (+ x 1))) ...)` inferring `y`'s type from `x`, (d) `if`-typing — a variable's type narrows in the then/else branches based on a `typep` test, (e) inference through one function call (callee return type informs caller), (f) negative test — a value with no type info uses boxed dispatch (regression guard so I can't accidentally claim "always unboxed")
  - [x] 9.2.4. Unboxing of fixnums and floats in hot loops. Acceptance: 4 benchmarks in `tests/lisp/unboxing-bench.lisp` each ≥ 10× faster than Phase 8 tree-walker: (a) fixnum sum loop `(loop for i fixnum from 0 to 1000000 sum i)`, (b) float dot-product over a 1M-element array, (c) integer factorial via `do`, (d) Mandelbrot pixel-test inner loop. NOT bail-able to "pattern-matched the one example" — the four benchmarks span different control structures
  - [x] 9.2.5. Inlining of small functions. `(declare (inline foo))` inlines at every call site in scope; `(declaim (inline foo))` inlines globally. Acceptance: 5 cases in `tests/lisp/inline.lisp`: (a) basic — no `call` instruction in `disassemble`, (b) transitive — inline function calls another inline function, both inline, (c) cross-compilation-unit — inline `declaim` in fileA, call in fileB compiled separately, both inlined, (d) recursive inline limited to 3 levels then bottoms out to a real call (no infinite expansion), (e) `(declare (notinline foo))` overrides global `(declaim (inline foo))`
  - [x] 9.2.6. Tail-call optimization. Split into 4 milestones:
    - [x] 9.2.6a. Direct self-call TCO. `(defun loop-forever () (loop-forever))` runs 60 seconds without stack growth (RSS / stack pointer monitored, no growth beyond startup baseline)
    - [x] 9.2.6b. Mutual recursion TCO. `even-p`/`odd-p` on `(expt 10 7)` (10M-deep alternating call chain) completes without stack overflow
    - [x] 9.2.6c. TCO through control forms — each of `if`/`progn`/`let`/`cond`/`when`/`unless`/`block` (when the call is in tail position) has a self-recursive test running 60 seconds with no stack growth
    - [x] 9.2.6d. Frame-counting instrumentation: `*tco-frame-counter*` counts active Zig frames during execution; `tests/lisp/tco-frame-count.lisp` runs a tail-recursive 1M-iteration call, asserts counter remains constant (proves no stack growth, not just "didn't crash")
  - [x] 9.2.7. The IR from `docs/codegen-ir.md` is built: the compiler lowers its tree to SSA basic blocks with phi nodes, and lowers the IR to bytecode. Acceptance: the ansi-test pass count in compiled mode is unchanged with the IR in the pipeline
  - [x] 9.2.8. Executable memory: zisp maps memory, writes instructions into it, makes it executable, and calls it (`MAP_JIT` and `pthread_jit_write_protect_np` on macOS aarch64, `mmap` and `mprotect` on Linux). Acceptance: a test generates a function that returns a fixnum and calls it on macOS aarch64 and Linux x86_64
  - [x] 9.2.9. Instruction encoders for aarch64 and x86_64, covering the instructions the IR lowers to. Acceptance: for every encoded instruction in `tests/codegen/`, the bytes match what `zig cc` assembles for the same instruction
  - [x] 9.2.10. Native code from the IR for fixnum arithmetic and comparison, branches, local variables, calls to global functions, and returns, with bytecode kept for any function containing a form the backend does not handle. Acceptance: `tests/run-codegen-tak.sh` runs native TAK within 2× of the tagged C version on both architectures
  - [x] 9.2.12. Non-local exits (`throw`, `return-from`, `go`, signaled conditions, `unwind-protect` cleanups) pass through native frames, and backtraces list native frames with their function names. Acceptance: the 6.5.3 backtrace corpus passes with every function compiled to native code
  - [x] 9.2.13. Native code is saved in FASLs and images and runs after loading. Acceptance: a FASL and an image holding native TAK load and run it
  - [x] 9.2.14. `compile` and `compile-file` produce native code by default. Acceptance: the ansi-test pass count in compiled mode is unchanged, and `disassemble` shows machine instructions for a compiled function
- [x] 9.3. `compile`, `compile-file`, FASLs
  - [x] 9.3.1. `(compile name function-form)` produces a compiled function — `(compiled-function-p result)` returns `t` (distinguishable from interpreted). Compiled function executes ≥2× faster than interpreted on a 1M-iteration tight loop (bytecode VM minimum; native if 9.2 done). NOT bail-able to "calls `eval` and returns the result"
  - [x] 9.3.2. `compile-file` for batch compilation to FASL
  - [x] 9.3.3. FASL format documented in `docs/fasl-format.md` BEFORE implementation: magic bytes, version word, host endianness handling (FASL files declare endianness; loader byte-swaps if mismatched), mmap-friendly layout (no fixups required for code/data alignment), forward-compatibility plan. Acceptance: a FASL produced on `x86_64-linux` loads correctly on `aarch64-darwin` and vice versa (CI runs cross-arch FASL test). Loading a future-version FASL on an older zisp signals `fasl-version-error` cleanly. Windows targets out of scope
  - [x] 9.3.4. `load` handles both source and FASL
  - [x] 9.3.5. Recompilation on source-newer-than-FASL
  - [x] 9.3.6. `compile` and `compile-file` signal a `style-warning` for a call to a function that is not defined by the end of the compilation unit and a `warning` for a reference to a variable that is neither bound nor special, and return warnings-p and failure-p the way the standard requires. Acceptance: compiling a file holding `(defun f (x) (undefined-function-here x y))` reports both, returns T for warnings-p and failure-p, and gives the same counts and return values as SBCL
- [x] 9.4. Optimization declarations
  - [x] 9.4.1. `(declare (optimize (speed N) (safety N) (debug N) (space N)))` with specific behaviors per level documented in `docs/optimize-levels.md`. At minimum: `(safety 0)` elides argument-count and type checks; `(safety 3)` runs all type assertions; `(speed 3)` enables aggressive inlining; `(debug 3)` preserves source positions and local-variable names through compilation. Acceptance: 12 cases in `tests/lisp/optimize-levels.lisp` spanning all four quality dimensions (≥3 cases per dimension), each asserting generated code differs measurably — `(safety 0)` strictly smaller than `(safety 3)` (byte-count via `disassemble`); `(speed 3)` ≥2× faster than `(speed 0)` on the bench loop (timing); `(debug 3)` preserves names visible in `disassemble`; `(space 3)` smaller code than `(space 0)`. NOT bail-able to "parsed and ignored" or to "speed-only optimization"
  - [x] 9.4.2. `(declare (type ...))` actually informs codegen (verified via `disassemble`: a function with `(declare (type fixnum x))` and `(+ x 1)` generates an unboxed integer add, not a generic dispatch)
  - [x] 9.4.3. `(declare (inline foo))`, `(declare (notinline foo))` — inline declaration causes the named function to inline at every call site in the declaration's scope (verified via `disassemble`)
  - [x] 9.4.4. `disassemble` output: one line per bytecode op (or native instruction post-9.2) with offset, opcode, operands, and source line where derivable from `(debug N)`. Acceptance: `(disassemble #'my-fn)` for a 10-line function produces output diffed against a golden file in `tests/disassemble-golden/`
- [x] 9.5. Image dump and load. Split into 6 milestones:
  - [x] 9.5.1. Format design: `docs/image-format.md` written BEFORE implementation. Covers magic, version, endianness, mmap layout, code-pointer fixup table, forward-compat plan
  - [x] 9.5.2. Heap walker reuses the GC marker to enumerate every reachable object. `tests/lisp/image-walk.lisp` allocates a known graph of 100 objects, walker visits exactly those (no over-count, no skips)
  - [x] 9.5.3. Per-type serializers — one for each heap object type (cons, symbol, string, vector, hash-table, function, package, etc.). Round-trip test per type: serialize then deserialize, asserted `equal`. 8+ types covered
  - [x] 9.5.4. Pointer fixup on load: image stores object IDs; loader allocates fresh objects, builds an ID→pointer table, fixes up all references in a second pass. `tests/lisp/image-roundtrip.lisp` saves a graph with shared substructure and cycles, loads, asserts `eq` identity preserved where original had `eq` identity
  - [x] 9.5.5. Cold start: `(save-image "demo.zimg")` followed by `zisp --image demo.zimg --eval '(my-fn)'` runs in ≤ 50ms cold-start on CI Linux runner. Image is byte-reproducible from the same source. NOT bail-able to "source-only loading" — the cold-start number is required
  - [x] 9.5.6. `ext:save-image` takes `:executable t` and `:toplevel`, and then writes one file that holds the zisp runtime and the image and runs the `:toplevel` function when started, with its exit code. Acceptance: a test saves an executable whose `:toplevel` prints its command-line arguments and exits with code 3, runs it with no `zisp` on the `PATH`, and gets the arguments and exit code 3
- [ ] 9.6. The Gabriel arithmetic and list benchmarks (`boyer`, `browse`, `ctak`, `dderiv`, `deriv`, `destructive`, `div2-test-1`, `div2-test-2`, `fft`, the three `frpoly` benchmarks, `puzzle`, `tak`, `takl`, `stak`, `traverse`, `triangle`) run within 10× of SBCL in compiled mode. Acceptance: the `tests/compare-bench.sh` table from the CI runner shows a zisp/SBCL ratio of 10 or less for each
- [ ] 9.7. Every unsafe cast in the collector (`@ptrCast`, `@alignCast`, `@ptrFromInt`, `@intFromPtr` in `src/runtime/gc.zig` and `src/runtime/heap.zig`) is replaced with a checked form where one exists, and each that remains runs in a test of a Debug build with safety checks on. Acceptance: for every cast left in those files, a test executes its line in a Debug build

Exit criteria: `cl-bench` numbers within an order of magnitude of SBCL on arithmetic and list benchmarks; cold start under 50ms for a saved image.

---

Phase 10: The "Zisp" Differentiators

Things no other CL implementation can easily do, because they don't have Zig underneath.

- [x] 10.1. `comptime` Lisp
  - [x] 10.1.0. **Prerequisite**: `docs/comptime-lisp.md` written defining: (a) the surface API (specific function/macro signatures), (b) one concrete worked example end-to-end (Lisp source → macroexpansion → Zig comptime → emitted code), (c) explicit out-of-scope list, (d) the bridge mechanism between Lisp macroexpansion and Zig comptime evaluation — specific protocol, not "they communicate somehow." No implementation work begins until this doc exists and is reviewed
  - [x] 10.1.1. Macros that can call into Zig `comptime` for cross-language code generation
  - [x] 10.1.2. Generate Zig `extern struct` definitions from Lisp `defstruct`. Acceptance: a Lisp `(defstruct point x y)` produces a `.zig` file containing the equivalent `extern struct`, compilable by `zig build-obj`
  - [x] 10.1.3. Type-check Lisp at the macro layer using Zig's type system as the source of truth
- [x] 10.2. Embedded / no-std
  - [x] 10.2.1. `-Dfreestanding=true` build links against a custom minimal-std (only `std.mem`, `std.math`, `std.meta` permitted). Acceptance: `zig build -Dfreestanding=true` succeeds AND `grep -rE "std\.(io|fs|os|process|time|http|net)" src/runtime/ src/eval/ src/reader/` returns no matches. CI runs the freestanding build on every commit so backsliding is immediate
  - [x] 10.2.2. `freestanding` build target
  - [x] 10.2.3. Minimal allocator interface (so user supplies their own on a microcontroller)
  - [x] 10.2.4. Strip out the file/stream/pathname code paths in `freestanding` builds
- [x] 10.3. WASM
  - [x] 10.3.1. `wasm32-freestanding` build
  - [x] 10.3.2. `wasm32-wasi` build with full file/stream support
  - [x] 10.3.3. Browser demo: REPL in a `<textarea>`
  - [x] 10.3.4. JS interop. **Prerequisite**: `docs/wasm-interop.md` written. Minimum demo: a 20-line Lisp program calls `console.log("hello")` and receives back a result from `Date.now()`. Acceptance: that demo runs in Chrome and Firefox; commit to `examples/wasm-repl/`
- [x] 10.4. C interoperability
  - [x] 10.4.1. FFI declarations (`defcfun`-style). Split:
    - [x] 10.4.1a. C-type representation in Lisp: `:int`, `:long`, `:pointer`, `:char`, `:float`, `:double`, plus type aliases (`size_t`, `off_t`)
    - [x] 10.4.1b. `defcfun` macro syntax: `(defcfun "strlen" :int (s :pointer))` parses and registers
    - [x] 10.4.1c. Argument marshalling (Lisp value → C ABI representation per type)
    - [x] 10.4.1d. Return-value unmarshalling (C return → Lisp value per type)
    - [x] 10.4.1e. Library lookup: `defcfun` resolves the symbol via `dlopen`/`dlsym` (or platform equivalent)
    - [x] 10.4.1f. Integration test: call `strlen` on a Lisp string, get back correct length on Linux and macOS
  - [x] 10.4.2. Direct C-ABI struct generation from Lisp `defstruct`
  - [x] 10.4.3. Callbacks (Lisp function → C function pointer). Implementation choice (libffi vs hand-rolled per-arch trampolines) documented in `docs/ffi-callbacks.md` BEFORE implementation. Acceptance: a Lisp function passed as comparator to `qsort(3)` correctly sorts a 100-element array on `x86_64-linux` and `aarch64-darwin` (CI runs both). Variadic callbacks are explicitly out of scope — but documenting that they're out of scope is a sub-bullet, not silence
  - [x] 10.4.4. `with-foreign-object`, `foreign-alloc`, `foreign-free`
- [x] 10.5. Allocator extensibility
  - [x] 10.5.1. Expose Zig's allocator interface at the Lisp level
  - [x] 10.5.2. `with-allocator` macro to scope allocations to an arena

---

Phase 11: Full ansi-test Compliance

Every test the suite's own driver runs passes, interpreted and compiled. The per-category harness reports 13597 of 17055 passing at the start of this phase. It also leaves out `environment/`, `files/`, `misc/` and `system-construction/`, about 1100 tests, and it loads a category's files without the auxiliary files that category's `load.lsp` loads first, so some of its failures are files that never loaded.

- [x] 11.1. Run the suite the way it runs itself
  - [x] 11.1.1. `zig build ansi-test` runs `doit.lsp` in a fasl-free copy of the suite: `init.lsp`, `gclload1.lsp`, `gclload2.lsp`, then `(regression-test:do-tests)`. It prints the total, the failure count and every failing test name, and exits non-zero on any failure. Acceptance: the total it prints equals `(length (regression-test::pending-tests))` before the run, and the four categories the old harness left out are in it
  - [x] 11.1.2. `tests/run-ansi.sh <category>` loads that category's own `load.lsp` after `gclload1.lsp`, so per-category counts add up to the full run's. Acceptance: the sum over all 24 categories equals the total from 11.1.1
  - [x] 11.1.3. `MODE=compile` runs the full suite with `ext:*evaluator-mode*` set to `:compile`, so every test runs as bytecode
  - [x] 11.1.4. Record the failing test names in `tests/ansi-failures.txt`, which rt reads as its expected failures. The harness fails when a test not in the file fails, and when a test in the file passes, so the file shrinks with each fix and never grows. Acceptance: fixing one test without removing its name from the file fails the run
- [x] 11.2. Implementation-dependent tests
  - [x] 11.2.1. Every note zisp disables (such as `:nil-vectors-are-strings`) is listed in `docs/ansi-test.md` with the CLHS section that permits zisp's behavior. A note is not disabled to hide a failure the standard does not permit. Acceptance: the notes `tests/lisp/ansi-rt.lisp` disables and the notes in the doc are the same list
  - [x] 11.2.2. Tests whose result depends on an implementation limit (fixnum width, `array-dimension-limit`, `char-code-limit`, float formats) pass against zisp's limits, not skipped
- [x] 11.3. Syntax
  - [x] 11.3.1. `reader/`: 0 failures
  - [x] 11.3.2. `printer/`: 0 failures, including `print-unreadable-object`, `*print-pretty*` layout and every `format` directive
- [x] 11.4. Evaluation
  - [x] 11.4.1. `symbols/`: 0 failures
  - [x] 11.4.2. `packages/`: 0 failures
  - [x] 11.4.3. `eval-and-compile/`: 0 failures, including `compile-file` and `load` of the files it writes, `macroexpand` environments and `define-compiler-macro`
  - [x] 11.4.4. `data-and-control-flow/`: 0 failures
  - [x] 11.4.5. `environment/`: 0 failures, including `describe`, `inspect`, `time`, `room`, `ed`, `dribble`, `apropos` and the `decode-universal-time` family
- [x] 11.5. Data types
  - [x] 11.5.1. `cons/`: 0 failures
  - [x] 11.5.2. `sequences/`: 0 failures
  - [x] 11.5.3. `arrays/`: 0 failures, including displaced, adjustable and fill-pointer arrays of every specialized element type
  - [x] 11.5.4. `strings/`: 0 failures
  - [x] 11.5.5. `characters/`: 0 failures
  - [x] 11.5.6. `hash-tables/`: 0 failures
  - [x] 11.5.7. `numbers/`: 0 failures, including float printing and reading round trips, `rational` and `rationalize`, and the irrational functions on complex arguments and branch cuts
  - [x] 11.5.8. `structures/`: 0 failures
  - [x] 11.5.9. `types-and-classes/`: 0 failures
- [x] 11.6. Files and streams
  - [x] 11.6.1. `pathnames/`: 0 failures
  - [x] 11.6.2. `files/`: 0 failures
  - [x] 11.6.3. `streams/`: 0 failures, including broadcast, concatenated, echo, synonym and two-way streams, and binary streams of every element type
- [x] 11.7. The rest of the suite
  - [x] 11.7.1. `conditions/`, `objects/` and `iteration/` still have 0 failures in the full run, with their auxiliary files loaded by `gclload1.lsp`
  - [x] 11.7.2. `system-construction/`: 0 failures
  - [x] 11.7.3. `misc/`: 0 failures
- [x] 11.8. Hold the line
  - [x] 11.8.1. `tests/ansi-failures.txt` and `tests/ansi-failures-compile.txt` are empty, and the harness no longer reads them
  - [x] 11.8.2. `doit.lsp` reports no failures interpreted and with `MODE=compile`
  - [x] 11.8.3. GitHub CI runs the full suite on every commit, so a change that breaks an ansi-test fails CI

---

Phase 12: Compare ansi-test Results with SBCL and CLISP

zisp passes every test the suite runs with `:nil-vectors-are-strings` switched off. This phase runs the same suite under SBCL and CLISP and compares results test by test, including the 73 tests that note switches off.

- [x] 12.1. Run the suite under the reference implementations
  - [x] 12.1.1. `tests/run-ansi-reference.sh sbcl` runs `doit.lsp` under SBCL in a fasl-free copy of the suite, with no notes switched off, and writes every test name with `pass` or `fail` to a results file. Acceptance: the file has one line per test, and its count equals the count SBCL's rt reports
  - [x] 12.1.2. `tests/run-ansi-reference.sh clisp` does the same under CLISP
  - [x] 12.1.3. `tests/run-ansi-suite.sh` writes zisp's results in the same format, interpreted and with `MODE=compile`, with a run that has no notes switched off
- [x] 12.2. Compare
  - [x] 12.2.1. `tests/compare-ansi.sh` reads the results files and lists each test whose result differs between zisp and SBCL or CLISP. Acceptance: on a results file edited to flip one test, it names that test
  - [x] 12.2.2. `docs/ansi-test.md` has a table of the 73 `:nil-vectors-are-strings` tests with the result of each under zisp, SBCL and CLISP
  - [x] 12.2.3. Each test SBCL or CLISP passes that zisp fails is fixed in zisp, or listed in `docs/ansi-test.md` with the CLHS section that permits zisp's behavior
- [x] 12.3. CI
  - [x] 12.3.1. GitHub CI installs SBCL and CLISP on the ubuntu runner and runs the comparison on every commit
  - [x] 12.3.2. A test that SBCL and CLISP both pass and zisp fails fails CI

---

Phase 13: Fix Bugs Found While Writing the Manual

Each item below was reproduced with `zig-out/bin/zisp`. An item is done when a test under `tests/` runs the input shown and passes on the behavior given.

- [x] 13.1. Crashes and hangs
  - [x] 13.1.1. A `handler-bind` handler running `(return-from nil 1)` with no enclosing block segfaults: `(handler-bind ((error (lambda (c) (return-from nil 1)))) (block nil (error "x")))`. Acceptance: it signals `control-error`, as the same `return-from` in a plain lambda does
  - [x] 13.1.2. An FFI call with a wrong-type argument segfaults: `(strlen 1)` on a `:pointer` parameter and `(atoi 1)` on a `:string` parameter. Acceptance: each signals `type-error`
  - [x] 13.1.3. `(loop for i from 1 to 10 by 0 collect i)` and `... by -1 ...` run forever. Acceptance: a `by` step that is not a positive number signals `type-error`
  - [x] 13.1.4. `printf 'q\n' | zisp -q` never ends: the debugger aborts at end of input, the REPL reads `q` again instead of moving past it, and later rounds print the variable's name from freed memory. Acceptance: a test pipes that input to the REPL and gets exactly one debugger banner in the output and an exit
- [x] 13.2. The command line and the REPL
  - [x] 13.2.1. An uncaught error in a script or `--eval` prints only the condition type, as `zisp: error: ProgramError` for `(error "Stock file is empty.")`. Acceptance: the condition's report is printed
  - [x] 13.2.2. `--eval '(load "nothing.lisp")'` reports `ProgramError` where `--load nothing.lisp` reports `FileError`. Acceptance: both report a `file-error` naming the file
  - [x] 13.2.3. `printf '(quit 3)\n' | zisp; echo $?` prints 0, and 3 with `-q`. Acceptance: the REPL exits with the code `quit` was given, with or without `-q`
  - [x] 13.2.4. The REPL reads all of stdin before it evaluates anything and prints no prompt. Acceptance: at a terminal each form is evaluated and printed after its line is entered, and a prompt is printed before each read
  - [x] 13.2.5. A script starting with `#!/usr/bin/env zisp` fails with `ReaderError`. Acceptance: a first line starting with `#!` is skipped, and a script with it runs when made executable
  - [x] 13.2.6. `*standard-input*` is an empty string stream: `printf 'a\nb\n' | zisp script.lisp` reads nothing, `(read-line)` under `--batch` signals end of file, and `y-or-n-p` cannot read piped input. Acceptance: `*standard-input*` reads the process's stdin
  - [x] 13.2.7. `*error-output*` writes to stdout, and the six standard stream variables hold one console stream rather than synonym streams. Acceptance: `*error-output*` writes to stderr, and `(synonym-stream-symbol *standard-output*)` returns a symbol
  - [x] 13.2.8. An uncaught error in a script prints only the report, such as `zisp: error: 5 is not of type LIST.` for a script whose `outer` calls `inner` with 5. Acceptance: it also prints the file and line of the form that was running and a backtrace that lists INNER and OUTER, to `*error-output*`, and the exit code stays 1
  - [x] 13.2.9. `ext:*command-line-arguments*` exists only when zisp runs a script file, so `zisp --batch -e '(print ext:*command-line-arguments*)' -- a b` fails to read the symbol. Acceptance: the symbol is always present, that command prints `("a" "b")`, and with no arguments after `--` it prints NIL
- [x] 13.3. Condition reports and slots
  - [x] 13.3.1. Arithmetic, file, end-of-file and parse errors have no report: `(princ-to-string c)` gives `"#<DIVISION-BY-ZERO>"`, `"#<FILE-ERROR>"`, `"#<PARSE-ERROR>"`. Several `program-error`s print as `#<PROGRAM-ERROR>`. Acceptance: each prints a message naming what failed
  - [x] 13.3.2. Index and bound errors (`(elt "abc" 5)`, `(subseq "abc" 1 10)`, `(find 3 '(1 2 3) :start 5)`) report "An argument is not of the type the function needs." without the value. An unknown `:external-format` such as `:ebcdic` reports the same. Acceptance: each report names the value and what was expected
  - [x] 13.3.3. `arithmetic-error-operation` and `arithmetic-error-operands` return NIL for `(/ 7 0)` and for a float overflow. Acceptance: they return the function and its arguments
  - [x] 13.3.4. An out-of-range integer FFI argument signals `type-error` whose `type-error-expected-type` is NIL. Acceptance: it is the C type's integer range
  - [x] 13.3.5. A caught `ext:fasl-version-error` returns NIL from `file-error-pathname`. Acceptance: it returns the fasl's pathname
  - [x] 13.3.6. `loop` syntax errors have the type `COMMON-LISP::%SIMPLE-PROGRAM-ERROR`, which `type-of` shows. Acceptance: `type-of` returns an exported condition type
  - [x] 13.3.7. `make-hash-table :weakness` signals a `program-error` with no message. Acceptance: the report names the unknown keyword
  - [x] 13.3.8. Reader errors report only `Error on the stream NIL.`, as for `ext:nosuch`. Acceptance: reading a symbol that is not external in its package reports the symbol and the package name, reading a name whose package does not exist reports that package name, and every other `reader-error` zisp signals reports what was wrong and the stream it came from
- [x] 13.4. Numbers and format
  - [x] 13.4.1. `(format nil "~2F" 0.5)` returns `".0"` and `(format nil "~2F" 0.7)` returns `"1.0"`. Acceptance: they return `".5"` and `".7"`
  - [x] 13.4.2. `(log (expt 10 400))` signals `floating-point-overflow`. Acceptance: it returns about 921.03, as SBCL does
  - [x] 13.4.3. `(log 0)` signals a plain `arithmetic-error`. Acceptance: it signals `division-by-zero`
  - [x] 13.4.4. `(/ 0.0 0.0)` signals `division-by-zero`. Acceptance: it signals `floating-point-invalid-operation`
  - [x] 13.4.5. `(make-random-state t)` seeds from the next draw of `*random-state*`, which starts from a fixed seed, so every run draws the same numbers. Acceptance: two processes calling `(random 1000000 (make-random-state t))` print different numbers
  - [x] 13.4.6. `alpha-char-p` returns NIL for U+01C6 and U+FB01, so `(string-capitalize "ǆemal")` returns `"ǆEmal"`. Acceptance: both are alphabetic, and capitalizing leaves the rest of the word lowercase
- [x] 13.5. The printer
  - [x] 13.5.1. Hash tables print as `#<heap-object ...>` through `prin1`, `print`, `~A` and the REPL. Acceptance: they print as `#<HASH-TABLE :TEST EQL :COUNT 0 ...>`
  - [x] 13.5.2. `(type-of (ext:make-weak-pointer "x"))` returns `ATOM`, and a weak pointer prints as `#<heap-object ...>`. Acceptance: `type-of` returns `EXT:WEAK-POINTER`, and the printed form names it
  - [x] 13.5.3. `*print-circle*` does not follow structure slots: a node whose `next` slot holds itself prints nested `#S(NODE ...)` down to `#<deep>`, and a structure shared through a slot gets no label. Acceptance: it prints `#1=#S(NODE :VALUE 1 :NEXT #1#)`
  - [x] 13.5.4. `*print-radix*` puts no marker on a ratio in base ten: `1/3` prints as `1/3`. Acceptance: it prints `#10r1/3`
  - [x] 13.5.5. When `*print-lines*` cuts output off, the last line keeps its trailing blank before ` ..`, as in `BETA  ..`. Acceptance: one space precedes ` ..`
  - [x] 13.5.6. An instance of a class with no slots prints with two spaces, as `#<PT  {F388BD9A8}>`. Acceptance: it prints with one space between the class name and the identity, as `#<PT {F388BD9A8}>`
- [x] 13.6. Structures
  - [x] 13.6.1. A `:read-only` slot can be written with `setf` on its accessor. Acceptance: there is no `setf` function for it, and the `setf` signals an error
  - [x] 13.6.2. A slot `:type` is not checked: `(make-bin :qty "many")` is accepted for an `integer` slot. Acceptance: at the default safety it signals `type-error`
  - [x] 13.6.3. `(documentation 'bin 'structure)` returns NIL when the `defstruct` has a docstring. Acceptance: it returns the docstring
- [x] 13.7. Streams and files
  - [x] 13.7.1. Opening an existing file for output with no `:if-exists` supersedes it. Acceptance: the default is `:error`, as the standard specifies for a pathname with no version
  - [x] 13.7.2. `(close out :abort t)` leaves a new output file on disk with its partial contents. Acceptance: a file the stream created is removed
  - [x] 13.7.3. `read-char` and `read-line` on an `(unsigned-byte 8)` stream return characters. Acceptance: they signal an error
  - [x] 13.7.4. `(read-byte in)` on a character stream reports `#<stream> is not of type STREAM.` Acceptance: the report says the stream is not a binary input stream
  - [x] 13.7.5. Invalid UTF-8 input decodes as Latin-1 without an error: bytes `104 105 255 10` read back as `"hiÿ"`. Acceptance: reading it signals a decoding error
  - [x] 13.7.6. `read` on an echo stream does not echo, where `read-char` and `read-line` do. Acceptance: `read` echoes the characters it consumes
  - [x] 13.7.7. `(logical-pathname-translations "SYS")` signals `file-error`. Acceptance: a `SYS` host is defined
  - [x] 13.7.8. `compile-file` on a file with a literal hash table (through `#.`) writes a text fasl containing `#<heap-object ...>` that fails to load with `reader-error`. Acceptance: the fasl loads and the table has the same entries
- [x] 13.8. EXT and the collector
  - [x] 13.8.1. With `*gc-verbose*` set, a collection that ends with more live bytes than it started with prints a wrapped reclaimed figure, such as `18446744073709466584 reclaimed`, from `before - live_bytes` in `src/eval/collect.zig`. Acceptance: the figure is never negative or wrapped
  - [x] 13.8.2. `(ext:save-image #p"stock.zimg")` signals `type-error`. Acceptance: it takes a pathname designator
  - [x] 13.8.3. `(ext:finalize obj 'note-closed)` signals `type-error`. Acceptance: it takes a function designator
  - [x] 13.8.4. `ext:quasiquote`, `ext:unquote` and `ext:unquote-splicing` are special forms that `special-operator-p` returns NIL for. Acceptance: it returns true for each
- [x] 13.9. WebAssembly
  - [x] 13.9.1. In the wasm build `(car 5)` reports "An argument is not of the type the function needs." where the native build reports "5 is not of type LIST." Acceptance: both builds report the same message
  - [x] 13.9.2. An unhandled error in the browser loader's `evaluate()` enters the debugger, which reads the rest of that text as debugger input, and `ok` stays true. Acceptance: `evaluate()` returns the error's report with `ok` false and the rest of the text unread
- [ ] 13.10. Time, documentation, and the environment
  - [ ] 13.10.1. `get-decoded-time` and `decode-universal-time` with no time zone return UTC with zone 0 instead of local time. Acceptance: with `TZ=America/Chicago` in December, `(get-decoded-time)` returns zone 6 and the hour the `date` command shows, and with `TZ=UTC` it returns zone 0
  - [ ] 13.10.2. `(documentation 'f 'function)` returns NIL after `(defun f () "doc" 1)`. Acceptance: it returns `"doc"`, for `defun`, `defmacro` and `defgeneric`, interpreted and compiled, and after the file is loaded from a FASL
  - [ ] 13.10.3. Built-in functions, macros and special variables have no docstrings: `(documentation 'car 'function)` returns NIL. Acceptance: every external symbol of `COMMON-LISP` that names a function, macro or special variable returns a docstring
  - [ ] 13.10.4. `machine-instance`, `software-version`, `short-site-name` and `long-site-name` return NIL. Acceptance: `machine-instance` returns the host name `hostname` prints, `software-version` returns the kernel release `uname -r` prints, and the site names return a string

Phase 14: Repository Badges

- [x] 14.1. Coverage badge
  - [x] 14.1.1. `.github/workflows/ci.yml` runs `zig build coverage` under kcov and uploads `coverage/test/cobertura.xml` to Codecov. Acceptance: Codecov shows a report for the latest commit on `main`
  - [x] 14.1.2. The README shows the Codecov badge for `main`. Acceptance: the badge shows the coverage percentage from that report
- [x] 14.2. Release badge
  - [x] 14.2.1. A GitHub release is published with a tag that matches the `version` in `build.zig.zon`. Acceptance: `https://img.shields.io/github/v/release/zisp-lang/zisp` shows that version
  - [x] 14.2.2. The README shows the release badge. Acceptance: the badge links to the latest release
- [x] 14.3. OpenSSF Scorecard badge
  - [x] 14.3.1. A Scorecard workflow runs on pushes to `main` and publishes its results. Acceptance: `https://api.scorecard.dev/projects/github.com/zisp-lang/zisp` returns a score
  - [x] 14.3.2. The README shows the Scorecard badge. Acceptance: the badge shows that score

Phase 15: Publish on Homebrew

- [x] 15.1. Release builds
  - [x] 15.1.1. `build.zig.zon` carries a release version and `zisp --version` prints it. Acceptance: a test runs `zisp --version` and checks it against `build.zig.zon`
  - [x] 15.1.2. `.github/workflows/release.yml` runs on a pushed `v*` tag, fails when the tag does not match the `build.zig.zon` version, and builds `-Doptimize=ReleaseFast` binaries for aarch64-macos, x86_64-macos, x86_64-linux and aarch64-linux. Acceptance: pushing a test tag produces the four binaries as workflow artifacts
  - [x] 15.1.3. Each binary is packed as a `.tar.gz` with `LICENSE`, and a `.sha256` file is written next to it. Acceptance: `shasum -a 256 -c` passes on each download
  - [x] 15.1.4. The workflow publishes a GitHub release for the tag with the archives and checksums attached. Acceptance: the release page lists all eight files, and each binary run with `--version` prints the tag's version
- [ ] 15.2. The tap
  - [x] 15.2.1. The repository `zisp-lang/homebrew-zisp` exists with `Formula/zisp.rb`. Acceptance: `brew tap zisp-lang/zisp` succeeds
  - [x] 15.2.2. `scripts/formula.sh <owner/repo> <tag>` writes the formula from the release's archives and checksums: one `url` and `sha256` per macOS and Linux architecture, `head` building from source with Zig 0.17.1, and a `test do` block that runs `zisp --batch --quiet --eval '(+ 1 2)'` and checks that it prints `3`. Acceptance: `brew audit --strict --formula zisp` passes on the result
  - [ ] 15.2.3. The release workflow writes the formula and pushes it to the tap with a token stored as the `TAP_TOKEN` secret, which can write only to `zisp-lang/homebrew-zisp`. Acceptance: after a release, the tap's `Formula/zisp.rb` names the new version
- [x] 15.3. Installing
  - [x] 15.3.1. `brew install zisp-lang/zisp/zisp` installs the release binary on macOS and Linux. Acceptance: `brew test zisp` passes on aarch64-macos and x86_64-linux
  - [x] 15.3.2. `brew install --HEAD zisp-lang/zisp/zisp` builds from `main`. Acceptance: the installed `zisp --version` runs
  - [x] 15.3.3. The README and https://zisp.org/docs/getting-started give the `brew tap` and `brew install` commands. Acceptance: following them on a machine without zisp installs a working `zisp`

- [ ] 15.4. A man page, `zisp.1`, covers every command-line option `zisp --help` lists, the environment variables zisp reads, and the exit codes. The release archives include it and the formula installs it. Acceptance: a test fails when `zisp --help` lists an option the man page does not, and `man zisp` opens the page after `brew install zisp-lang/zisp/zisp`

Phase 16: zisp.org

- [x] 16.1. The home page shows the ansi-test results: tests passed interpreted and compiled, beside SBCL's and CLISP's, with the date of the run and a link to the CI run they came from. Acceptance: the numbers match `zig-out/ansi-results/*.txt` from that run
- [x] 16.2. zisp.org hosts the browser REPL built by `zig build wasm`, and the WebAssembly card on the home page links to it. Acceptance: typing `(+ 1 2)` into the hosted page prints `3`
- [x] 16.3. The hero example is one program instead of three unrelated snippets, and it does not repeat what `area.lisp` shows. Acceptance: running it with `zisp` prints the output shown under it
- [x] 16.4. The examples include programs for what zisp has beyond the standard
  - [x] 16.4.1. An example embeds zisp in a Zig program. Acceptance: it builds with `zig build` and prints the output shown
  - [x] 16.4.2. An example has Lisp macros that hand Zig expressions to Zig comptime. Acceptance: it builds and prints the output shown
  - [x] 16.4.3. An example saves a session with `ext:save-image` and starts from it. Acceptance: running the commands shown prints the output shown
  - [x] 16.4.4. An example calls JavaScript from Lisp with `js:call` in the browser build. Acceptance: it runs in the hosted REPL and prints the output shown
- [x] 16.5. `words.lisp` prints its counts in an order the standard defines, instead of the order `maphash` visits them. Acceptance: the output is the same in zisp, SBCL and CLISP
- [x] 16.6. The install section says zisp is built from source and has no binary releases yet, and gives the Homebrew commands once the tap exists. Acceptance: the section matches how zisp can be installed on the day it is deployed
- [x] 16.7. Every example on the home page is run by a test, so a change to zisp that alters an example's output fails. Acceptance: changing one shown output line makes the test fail

Phase 17: Speed Against SBCL

- [x] 17.1. Benchmark runner
  - [x] 17.1.1. `tests/run-bench.sh <lisp>` runs a fixed list of `vendor/cl-bench` benchmarks under zisp (interpreted and compiled), SBCL, or CLISP: the Gabriel set (`boyer`, `browse`, `ctak`, `dderiv`, `deriv`, `destructive`, `div2`, `fft`, `frpoly`, `puzzle`, `tak`, `takl`, `stak`, `traverse`, `triangle`), plus `richards`, `crc40`, `bignum`, `ratios`, `hash`, `arrays`, `clos`, and `deflate`. Acceptance: each implementation runs every benchmark to completion, or the benchmark is listed in the script with the condition zisp signals
  - [x] 17.1.2. Each benchmark checks its result against a known value, so a run that skips the work fails. Acceptance: breaking one benchmark's result makes the runner exit non-zero
  - [x] 17.1.3. Each benchmark runs 5 times in one process after a warm-up run, and the runner records the median CPU time (`get-internal-run-time`) to `zig-out/bench-results/<lisp>.txt`, one `name seconds` line each. Acceptance: two runs on one machine agree within 10% on every benchmark
  - [x] 17.1.4. `tests/compare-bench.sh` prints a table of each benchmark's time in zisp, SBCL, and CLISP, the zisp/SBCL and zisp/CLISP ratios, and the geometric mean of each ratio. Acceptance: the table's ratios match the numbers in the three results files
- [ ] 17.2. Benchmark regression check
  - [ ] 17.2.1. The first ratios measured by the CI benchmark job (17.3.1) are committed to `tests/bench-baseline.txt`, because a ratio measured on one machine does not carry over to another. Acceptance: the file holds a zisp/SBCL and zisp/CLISP ratio for every benchmark in 17.1.1
  - [ ] 17.2.2. `tests/check-bench.sh` fails when a benchmark's zisp/SBCL ratio is more than 15% above its baseline, and prints the benchmark, the baseline, and the new ratio. The check compares ratios rather than seconds, and the baseline comes from the same CI runner that runs the check. Acceptance: a commit that adds a delay to `funcall` fails the check, and the commit before it passes
  - [ ] 17.2.3. When a benchmark's ratio is at least 10% below its baseline, the check prints its new baseline line so the improvement can be committed and the check's limit drops with it. Acceptance: running the check after a speedup prints the lines to commit
- [ ] 17.3. Benchmarks in CI
  - [ ] 17.3.1. `.github/workflows/ci.yml` builds zisp `-Doptimize=ReleaseFast`, runs the benchmarks under zisp and SBCL on the same runner, and runs `tests/check-bench.sh`. Acceptance: the job passes on `main` and fails on the 17.2.2 delay commit
  - [ ] 17.3.2. The job uploads the three results files and the comparison table as artifacts. Acceptance: the artifacts of a run on `main` hold every benchmark
- [ ] 17.4. Faster than SBCL
  - [ ] 17.4.1. `-Dprofile` builds a sampling profiler, replacing the placeholder option, that reports where time goes both in zisp's Zig functions and in the Lisp functions being run. Acceptance: profiling a program that spends most of its time in one known Lisp function lists that function first, along with the Zig functions it spends the most time in
  - [ ] 17.4.2. `docs/perf-baseline.md` records the 17.2.1 table and, for each benchmark slower in zisp than in SBCL, the profile from `-Dprofile` and the three functions where zisp spends the most time. Acceptance: every benchmark slower than SBCL has its profile
  - [ ] 17.4.3. Every benchmark runs faster in zisp than in SBCL in compiled mode. Acceptance: the CI comparison table shows no zisp/SBCL ratio above 1

Phase 18: Threads

- [ ] 18.1. Threads, locks, and condition variables with the bordeaux-threads API (`make-thread`, `join-thread`, `current-thread`, `make-lock`, `with-lock-held`, `make-condition-variable`, `condition-wait`, `condition-notify`). Acceptance: bordeaux-threads' test suite passes under zisp
- [ ] 18.2. Each thread has its own dynamic bindings of special variables. Acceptance: two threads that bind the same special variable each read their own value, and the global value is unchanged
- [ ] 18.3. Each thread allocates from its own nursery and allocator. Acceptance: with 8 threads allocating at once, each thread's allocation count matches the objects it made and no allocation takes a shared lock
- [ ] 18.4. Foreign threads can call into Lisp through the C interface. Acceptance: a C library that starts its own thread calls a Lisp callback, and the callback's result reaches the C side
- [ ] 18.5. Hash tables can be read and written from several threads without a lock. Acceptance: 8 threads each insert 100000 distinct keys into one table, and the table then holds all 800000

Phase 19: Streams, Sockets, and Weak Tables for Libraries

- [ ] 19.1. Gray streams: the `fundamental-*-stream` classes and the generic functions (`stream-read-char`, `stream-write-char`, `stream-read-byte`, `stream-write-byte`, and the rest of the Gray protocol), so a program can define its own stream classes. Acceptance: trivial-gray-streams' tests pass, and flexi-streams loads with Quicklisp and its tests pass
- [ ] 19.2. TCP sockets: connect, listen, accept, read, write, and close, as binary and character streams. Acceptance: usocket loads with Quicklisp and its test suite passes
- [ ] 19.3. Weak hash tables: `make-hash-table` takes `:weakness` with `:key`, `:value`, `:key-and-value`, and `:key-or-value`. Acceptance: for each weakness, an entry whose weak part nothing else refers to is gone after `(gc)`, and an entry still referred to stays

Phase 20: Editor Integration

- [ ] 20.1. SLIME's Swank server runs in zisp, so Emacs with SLIME connects to it and evaluates, completes symbols, finds definitions, and opens the debugger on an error. Acceptance: SLIME's own test suite, run in batch Emacs against zisp, passes
- [ ] 20.2. SLY's Slynk server runs in zisp, so Emacs with SLY connects to it. Acceptance: SLY's own test suite, run in batch Emacs against zisp, passes

Phase 21: SBCL's Regression Tests

- [ ] 21.1. `vendor/sbcl-tests` is a git submodule pinned to an SBCL release tag, and `tests/run-sbcl-tests.sh` loads each `*.pure.lisp` and `*.impure.lisp` file under zisp with a `TEST-UTIL` package providing `with-test`, `assert-error`, `checked-compile` and the other helpers the files use, and writes one line per `with-test` form with its name and pass, fail, or skip. Acceptance: the script runs every file under a per-file time limit and writes a results file in the same format as `zig-out/ansi-results/`
- [ ] 21.2. Every `with-test` form is listed as a behavior test or an internals test in `tests/sbcl-tests-selection.txt`, written by a script. A test is an internals test, and is skipped, when its body names a symbol from one of SBCL's internal packages (`SB-KERNEL`, `SB-C`, `SB-VM`, `SB-IMPL`, `SB-INT`, `SB-PCL`, `SB-DI`, `SB-FASL`, `SB-LOCKLESS`, `SB-ALIEN-INTERNALS` and the other packages the SBCL manual does not document). A test that uses only standard Common Lisp or SBCL's documented extensions is a behavior test, and its extension calls map to zisp's equivalents. Acceptance: rerunning the script on the same SBCL tag writes the same file
- [ ] 21.3. Every behavior test passes in zisp interpreted and compiled, or is listed in `docs/sbcl-tests.md` with the CLHS section that permits zisp's result. Acceptance: `tests/run-sbcl-tests.sh` reports no failure outside that list
- [ ] 21.4. CI runs the behavior tests on every commit, and a test that passed before and fails now fails the job. Acceptance: a commit that breaks one passing test fails CI

Phase 22: Gaps Found Against the SBCL Manual

Each item was found by running the same input in zisp and SBCL 2.6.11 while reading the matching chapter of the SBCL manual. An item is done when a test under `tests/` runs the input shown and passes on the behavior given.

- [ ] 22.1. Bugs
  - [ ] 22.1.1. `(compile 'm (lambda (form env) ...))` on a macro name installs an ordinary function, so `(m 4)` then fails with "M takes 2 arguments". Acceptance: the macro function is replaced, `(m 4)` expands with the new definition, and `(compile 'm)` with no definition leaves `(compiled-function-p (macro-function 'm))` true
  - [ ] 22.1.2. `compile` rejects `(setf name)` function names. Acceptance: `(compile '(setf my-place) '(lambda (v x) (list :set x v)))` returns `(setf my-place)`, and `(setf (my-place 1) 2)` returns `(:set 1 2)`
  - [ ] 22.1.3. `compile` returns NIL for warnings-p and failure-p when a `warning` is signaled while compiling, as from a `macrolet` that calls `warn`. Acceptance: it returns T T, as `compile-file` does for the same code
  - [ ] 22.1.4. `compile-file :print t` prints nothing for each top-level form. Acceptance: it prints one line per top-level form naming the form
  - [ ] 22.1.5. The REPL prints only the first value of a form: `(values 1 2)` prints `1`. Acceptance: it prints `1` and `2` on separate lines, and `(values)` prints nothing
  - [ ] 22.1.6. A name conflict from `use-package` or `export` signals a plain `package-error` with no restarts and a report naming only the function. Acceptance: it signals a correctable error whose report names the conflicting symbols, with restarts that keep the old symbol or take the new one, and picking either finishes the `use-package`
  - [ ] 22.1.7. `ensure-generic-function` drops `:declare`. Acceptance: `(generic-function-declarations (ensure-generic-function 'egf :lambda-list '(x) :declare '((optimize speed))))` returns `((optimize speed))`
  - [ ] 22.1.8. `(handler-case (progn (defun car (x) x) 1) (error (e) 2))` ends the process with `zisp: error: NotCallable`. Acceptance: it returns a value or signals a Lisp condition, and the process keeps running
  - [ ] 22.1.9. Tracing a macro makes calls to it fail with "APPLY was given 2 arguments". Acceptance: after `(defmacro mm (x) x)` and `(trace mm)`, `(mm 3)` returns 3 and prints the trace lines
  - [ ] 22.1.10. Redefining a traced function drops the tracing while `(trace)` still lists it. Acceptance: after `(trace g)` and a new `(defun g ...)`, a call to `g` prints trace lines, or `(trace)` no longer lists `g`
  - [ ] 22.1.11. In interpreted mode, tail calls through `let`, `funcall`, `apply`, `multiple-value-call` and an `flet` function exhaust the stack, and a self call in tail position inside a method exhausts it in both modes. Acceptance: each of those loops runs 3,000,000 iterations in both modes without `storage-condition`
  - [ ] 22.1.12. An error inside a finalizer escapes past every handler and ends the process. Acceptance: a finalizer that calls `error` prints a warning naming the finalizer and the error, and the forms after the collection run
  - [ ] 22.1.13. In interpreted mode a closure used as a finalizer keeps its object alive, so the finalizer never runs. Acceptance: a closure finalizer that does not refer to its object runs after two `(ext:gc)` calls in both modes
  - [ ] 22.1.14. `(slot-makunbound pt 'y)` on a structure reports `%INSTANCE-WRAPPER cannot be called`. Acceptance: it signals an error whose report names the slot and the structure
  - [ ] 22.1.15. `ext:*gc-nursery-bytes*` is exported but unbound. Acceptance: it holds the nursery size in bytes
  - [ ] 22.1.16. A write to a closed pipe signals a `simple-error` reading "WriteFailed", and after a handler deals with it the process still prints `error: WriteFailed` and exits 1. A script piped into `head -1` prints the same Zig error. Acceptance: the write signals a `stream-error` naming the stream, a handled error does not change the exit code, `(ext:exit 9)` in the handler exits 9, and an unhandled broken pipe in a script exits without printing a Zig error name
  - [ ] 22.1.17. `directory` treats `*` inside a name as a wildcard while `wild-pathname-p` says that pathname is not wild. Acceptance: `(wild-pathname-p #p"a*b.txt")` is true, and `?` in a name matches one character in `directory`
  - [ ] 22.1.18. Reports that name an internal function instead of the problem: `(proclaim '(optimize (speed 4)))` reports `%PROCLAIM cannot be called`, `(compile nil '(lambda () (let ((1 2)) 1)))` reports `%COMPILE-LAMBDA cannot be called`, and `(eval '(do ((1 2)) (t)))` reports "An argument is not of the type the function needs.". Acceptance: each report names the bad value and the form it appeared in, and a bad optimize value or unknown quality warns and is ignored
  - [ ] 22.1.19. Conditions with no report: `(compile nil '(lambda () (if)))` reports `#<PROGRAM-ERROR>`, a `defpackage` with an unknown option reports `#<PROGRAM-ERROR>`, and a plain `style-warning` reports `#<STYLE-WARNING>`. Acceptance: each report says what was wrong
  - [ ] 22.1.20. `do` accepts a step list whose variable is not a symbol: `(do ((current l (cdr current)) ((atom current) nil)) ...)` binds a variable named `(ATOM CURRENT)`. Acceptance: it signals an error naming the bad variable
  - [ ] 22.1.21. Every file failure is a plain `file-error` reporting "File error on X." with no reason. Acceptance: opening a missing file, opening an existing file with `:if-exists :error`, and deleting a missing file each report the reason, and each signals a `file-error` subtype zisp exports
  - [ ] 22.1.22. A decoding error offers no restarts, and writing a character a stream cannot encode signals a `type-error`. Acceptance: a decoding error offers `use-value`, and a handler using it with `"?"` reads `"hi?"` from bytes `68 69 FF`, and writing `λ` to a `:latin-1` stream signals an encoding error that names the character and the stream
- [ ] 22.2. Compiler diagnostics
  - [ ] 22.2.1. The compiler warns about a constant that conflicts with a declared or required type, such as `(car 5)` or a fixnum variable bound to `"str"`, and `compile` returns T for warnings-p. Acceptance: both cases warn, with the same warnings-p and failure-p as SBCL
  - [ ] 22.2.2. The compiler warns about a call to a known function with the wrong argument count, as `(car 1 2)` or `(cons 1)`, and about an unknown keyword, as `(position 1 (list 1) :bogus 2)`. Acceptance: each warns with the same severity as SBCL
  - [ ] 22.2.3. The compiler gives a style warning for a variable that is bound and never used, for a variable declared `ignore` that is used, and for an unknown declaration. Acceptance: each warns, and `(declaim (declaration bogus-decl))` silences the unknown-declaration warning
  - [ ] 22.2.4. A compiler warning names the file, the top-level form it is in, and the source form it is about, and `compile-file` ends with a count of the warnings. Acceptance: compiling a file with one warning prints those four things
  - [ ] 22.2.5. An error during macroexpansion inside `compile-file` is reported as a compiler error, the rest of the file compiles, and `compile-file` returns failure-p T. Calling the function later signals the error. Acceptance: a file whose second form uses a macro that calls `error` writes a fasl, reports the error, and returns T T
  - [ ] 22.2.6. A read error inside `compile-file` reports the file, line and column, and `compile-file` returns NIL T T. Acceptance: a file with an unclosed list and a file naming a missing package each give that report and those values
  - [ ] 22.2.7. Compiler notes: a `compiler-note` condition the compiler signals where it cannot open-code an operation under `(optimize speed)`, and a declaration that muffles conditions in a region of code. Acceptance: compiling the SBCL manual's `(zerop (mod (+ x y z) 3))` example with fixnum declarations and `(optimize speed)` signals at least one note, and the muffling declaration silences it
  - [ ] 22.2.8. Redefining a function in a different file or with `defun` again gives a style warning naming the function. Acceptance: `(defun f () 1) (defun f () 2)` warns once, and a `*muffled-warnings*` binding silences it
  - [ ] 22.2.9. Policy introspection: a function that prints the current optimize policy and one that restricts a quality to a minimum. Acceptance: after restricting safety to 1, `(declare (optimize (safety 0)))` code still checks types
  - [ ] 22.2.10. `ext:*evaluator-mode*` accepts only `:interpret` and `:compile`. Acceptance: setting it to `:bogus` signals a `type-error`
- [ ] 22.3. Types and declarations
  - [ ] 22.3.1. Interpreted mode checks type declarations and `the`. Acceptance: `(defun f1 (x) (declare (fixnum x)) x)` then `(f1 "a")` signals `type-error` in both modes, and so do a `let` with a type declaration and `(the fixnum x)`
  - [ ] 22.3.2. Every type declaration on a variable is checked, not only the first. Acceptance: with `(declare (type (integer 3 17) x) (type (integer 0 10) x))`, `(f5 15)` signals `type-error` in both modes
  - [ ] 22.3.3. `ftype` proclamations are checked at calls and returns, and so are `values` declarations and a return type of NIL. Acceptance: `(declaim (ftype (function (fixnum) string) f4))` with `(defun f4 (x) x)` makes `(f4 1)` and `(f4 "a")` signal `type-error` in both modes
  - [ ] 22.3.4. `(declaim (type fixnum *v*))` is enforced on `setf` and on binding. Acceptance: `(setf *v* "a")` and `(let ((*v* "b")) *v*)` each signal `type-error`
  - [ ] 22.3.5. Specialized arrays for `(unsigned-byte 16)`, `(unsigned-byte 32)`, `(unsigned-byte 64)`, the signed widths, `fixnum`, `single-float`, `double-float` and the complex floats. Acceptance: `upgraded-array-element-type` returns each type itself, `(make-array 3 :element-type 'double-float)` holds `0.0d0`, and storing `"x"` in a `single-float` array or `-1` in an `(unsigned-byte 32)` array signals `type-error`
  - [ ] 22.3.6. IEEE special values: constants for positive and negative infinity in each float format, predicates for infinity, NaN, trapping NaN and denormals, and a macro that masks float traps in its body. Acceptance: inside the macro with traps masked, `(/ 1.0 0.0)` returns positive infinity, the infinity predicate is true of it, and `(- inf inf)` satisfies the NaN predicate
  - [ ] 22.3.7. `defglobal`: a global variable that cannot be bound dynamically. Acceptance: `(defglobal *g* 10)` defines it, and `(let ((*g* 1)) ...)` signals an error
  - [ ] 22.3.8. Redefining a constant with a value that is not `eql` signals an error with a `continue` restart and keeps the old value. Acceptance: a second `(defconstant +c+ '(1 4))` signals, and after `continue` `+c+` still holds the first list
  - [ ] 22.3.9. Redefining a structure with different slots signals an error with a `continue` restart. Acceptance: `(defstruct rs a b)` then `(defstruct rs a)` signals before redefining
  - [ ] 22.3.10. `(setf (slot-value pt 'x) "str")` on a structure slot declared `:type fixnum` signals `type-error`. Acceptance: it does, and the slot keeps its value
- [ ] 22.4. Block compilation and declarations
  - [ ] 22.4.1. `compile-file` takes `:block-compile` and `:entry-points`, and block compilation makes calls between functions in the file local, leaving only the entry points defined globally. Acceptance: with `:entry-points '(bfun2)`, the entry point works and the other function in the file is not `fboundp`
  - [ ] 22.4.2. The declarations `freeze-type`, `maybe-inline`, `global` and `always-bound` are accepted with SBCL's meaning. Acceptance: a `maybe-inline` function is inlined where a local `inline` declaration asks for it, and reading an `always-bound` variable that was never bound is rejected at declaration time
- [ ] 22.5. Startup, exit, and the command line
  - [ ] 22.5.1. `ext:exit` takes `:code`, `:abort` and `:timeout`. Acceptance: `(ext:exit :code 7)` exits with 7, and `(unwind-protect (ext:exit :code 3 :abort t) (write-line "cleanup"))` exits with 3 and prints nothing
  - [ ] 22.5.2. `ext:*init-hooks*`, `ext:*exit-hooks*` and `ext:*save-hooks*` run at startup, at exit, and before `save-image`. Acceptance: a function pushed onto `*exit-hooks*` runs before `(ext:exit :code 2)` exits with 2, and one on `*init-hooks*` saved in an image runs when the image starts
  - [ ] 22.5.3. zisp loads `~/.zisprc` at startup when it exists, and `--no-userinit` skips it. Acceptance: with HOME pointing at a directory whose `.zisprc` defines a variable, the variable is bound in the REPL, and unbound with `--no-userinit`
  - [ ] 22.5.4. The options `--noinform`, `--disable-debugger`, `--non-interactive` and `--noprint`. Acceptance: with `--disable-debugger`, an unhandled error prints the report and a backtrace and exits 1 without reading more input, and with `--noprint`, piped `(+ 1 2) (print :x)` prints only `:X`
  - [ ] 22.5.5. A `--control-stack-size` option. Acceptance: recursion 1,000,000 deep that exhausts the default stack completes with a larger size
  - [ ] 22.5.6. `--script` with no file name reads the script from stdin. Acceptance: `echo '(write-line "from stdin")' | zisp --script` prints `from stdin` and exits 0
  - [ ] 22.5.7. A variable holding the full argument vector including the program path, and one holding the path of the running image. Acceptance: a script run as `zisp --script f.lisp a b` sees the program path followed by its arguments
  - [ ] 22.5.8. `ext:disable-debugger` and `ext:enable-debugger`. Acceptance: after `(ext:disable-debugger)`, an unhandled error prints the report and a backtrace and exits 1, and `enable-debugger` restores the `Debug>` prompt
  - [ ] 22.5.9. Lisp handlers for SIGHUP, SIGTERM and SIGQUIT, and a `without-interrupts` macro that defers them. Acceptance: a handler installed for SIGHUP runs when the process receives SIGHUP, and a signal sent inside `without-interrupts` is handled after the body ends
  - [ ] 22.5.10. SIGTERM makes zisp exit through `ext:exit`, so `unwind-protect` cleanups run. Acceptance: `kill -TERM` during `(unwind-protect (sleep 10) (write-line "cleanup"))` prints `cleanup`
  - [ ] 22.5.11. A function returning the whole environment as a list of `NAME=value` strings. Acceptance: its result contains `HOME=` followed by the value of HOME
  - [ ] 22.5.12. Running a program returns a process object: `:wait nil`, process status and exit code, killing and waiting for the process, `:stream` input and output, `:environment` and `:directory`. Acceptance: a test starts `cat` with `:wait nil` and stream input and output, writes a line and reads it back, closes the input, waits, and gets exit code 0, and runs `pwd` with `:directory` set and reads that directory
- [ ] 22.6. Debugger, trace, and backtrace
  - [ ] 22.6.1. `trace` takes `:condition`, `:break`, `:print`, `:print-after`, `:report` and `:wherein`, with a way for those forms to read the traced call's arguments. Acceptance: for each option, a scripted session matches SBCL's behavior on `(trace fact :condition ...)` and the others listed in the SBCL manual's chapter on tracing
  - [ ] 22.6.2. `trace` accepts `(method name specializers)`, local functions written `(labels name :in outer)` and `(flet name :in outer)`, and a package name, which traces every function in the package. Acceptance: tracing `(method area (integer))` prints the method's call and return
  - [ ] 22.6.3. `(trace gf :methods t)` traces each method of a generic function as well. Acceptance: calling the generic function prints the generic function's call and, nested inside it, the method's
  - [ ] 22.6.4. Trace output numbers each call's depth and indents nested calls, and a call with no arguments prints as `(G0)`. A traced function that exits non-locally prints a line saying so. Acceptance: `(fact 3)` traced prints depths 0 to 3 indented, and `(catch 'k (h 1))` with `h` throwing prints an exited-non-locally line
  - [ ] 22.6.5. `trace` of an undefined name warns and does not trace it, instead of entering the debugger. Acceptance: `(trace no-such-fn)` prints a warning and returns NIL
  - [ ] 22.6.6. `*break-on-signals*` enters the debugger with a `continue` restart that resumes signaling. Acceptance: `(let ((*break-on-signals* 'warning)) (signal 'simple-warning ...) :done)` with `continue` chosen returns `:done`
  - [ ] 22.6.7. Backtrace frames name local and anonymous functions as `(FLET LOC :IN LF)` and `(LAMBDA (Z))`, and show defaulted optional and keyword arguments. Acceptance: the backtrace for an error inside `loc`, inside an anonymous function, and inside `(ss 1)` with defaulted `k` and `q` matches those forms
  - [ ] 22.6.8. Debugger commands to return a value from a selected frame and to restart a frame. Acceptance: returning 41 from `inner` in `(+ 1 (inner 5))` makes the form return 42, and restarting the frame after redefining `inner` reruns it with the new definition
  - [ ] 22.6.9. At `Debug>`, an integer with no matching restart is evaluated, and a restart can be named by an unambiguous prefix. Acceptance: `41` prints 41, and `:r ab` chooses `abort`
  - [ ] 22.6.10. The debugger banner shows the frame where the error happened and its source form. Acceptance: the banner for `(car x)` inside `inner` shows `(INNER 5)` and `(CAR X)`
  - [ ] 22.6.11. Debugger commands that reprint the condition and restarts, print the current frame's call, and describe the current frame's function. Acceptance: a scripted session runs each and matches the expected output
  - [ ] 22.6.12. Breakpoints: set one at a function's start or end or at a code location, list and delete them, with an optional condition and printing. Acceptance: a breakpoint at the start of `fact` with a condition on its argument stops only when the condition holds
  - [ ] 22.6.13. `ext:backtrace` takes `:count`, and there is a function that prints a backtrace to a stream and one that calls a function on each frame. Acceptance: `(ext:backtrace :count 1)` returns one frame, and mapping over frames with `:count 3` calls the function 3 times
  - [ ] 22.6.14. A hook that replaces the debugger for every entry, including `break`, and a variable of printer settings bound while the debugger prints. Acceptance: a function in the hook is called by `(break)`, and binding `*print-length*` to 2 in the debugger's settings shortens a long list in a frame
- [ ] 22.7. Reader, packages, and Unicode
  - [ ] 22.7.1. Package-local nicknames: `defpackage` takes `:local-nicknames`, `:package-local-nicknames` is in `*features*`, and there are functions to add, remove and list them. Acceptance: inside a package with `(:local-nicknames (:bar :foo))`, `bar:x` reads as `foo:x`, and outside it `bar` is not a nickname
  - [ ] 22.7.2. Package locks: the `COMMON-LISP` and `EXT` packages are locked, and defining, binding, unexporting or renaming their symbols signals a `package-error` subtype with a restart that proceeds. Acceptance: `(defun list (x) x)`, `(defmacro when (a) a)`, `(unexport 'car "CL")` and `(rename-package "CL" "CL2")` each signal, and a `without-package-locks` body allows them
  - [ ] 22.7.3. A `defpackage` that differs from the existing package warns. Acceptance: `(defpackage :p2 (:export #:a #:b))` then `(defpackage :p2 (:export #:a))` warns naming `P2:B`
  - [ ] 22.7.4. `pkg::(a b c)` reads every symbol in the list in that package. Acceptance: `(read-from-string "foo::(a b c)")` returns `(foo::a foo::b foo::c)`
  - [ ] 22.7.5. The reader normalizes symbol names to NFKC. Acceptance: `(symbol-name (read-from-string "ﬁx"))` is `"FIX"`
  - [ ] 22.7.6. Decimal rational syntax. Acceptance: `1.5r0` reads as `3/2`, and with `*read-default-float-format*` bound to `rational`, `0.1` reads as `1/10`
  - [ ] 22.7.7. `#\u00e1`, `#\ue1` and `#\u+00e1` read as the character with that code. Acceptance: each reads as `(code-char 225)`
  - [ ] 22.7.8. `digit-char-p` and `alphanumericp` accept Unicode decimal digits. Acceptance: `(digit-char-p (code-char #x0663))` is 3, and `(alphanumericp (code-char #x0663))` is true
  - [ ] 22.7.9. Unicode property functions: general category, script, block, east Asian width, numeric value, whitespace, and the break classes. Acceptance: the general category of `#\a` is `:Ll`, and the script of `(code-char 955)` is Greek
  - [ ] 22.7.10. Unicode string functions: NFC, NFD, NFKC and NFKD normalization, casefold, titlecase, and canonical-equivalence comparison. Acceptance: `é` as one code point and as `e` plus a combining accent compare equal, and casefold of `"Straße"` is `"strasse"`
  - [ ] 22.7.11. Breaking a string into graphemes, words, sentences and lines. Acceptance: `e` plus a combining accent is one grapheme
- [ ] 22.8. Collector, hash tables, random numbers, and time
  - [ ] 22.8.1. `ext:gc` takes `:full` and `:gen`. Acceptance: `(ext:gc :full t)` runs a full collection, counted as one in `room`'s figures
  - [ ] 22.8.2. `ext:finalize` takes `:dont-save`, which drops the finalizer from a saved image. Acceptance: a finalizer registered with `:dont-save t` is absent after the image is loaded
  - [ ] 22.8.3. `ext:weak-pointer` names a class, and the predicate is also available as `weak-pointer-p`. Acceptance: `(find-class 'ext:weak-pointer)` returns a class
  - [ ] 22.8.4. `*after-gc-hooks*`, total bytes allocated, bytes allocated between collections as a settable value, total collection time, generation figures, a function that reports the path from roots to an object, and a macro that pins objects for its body. Acceptance: a hook function runs after `(ext:gc)`, and total bytes allocated grows by at least 8000 after allocating 1000 conses
  - [ ] 22.8.5. `make-hash-table` takes `:hash-function`, and a new test can be defined by name with its hash function. Acceptance: a table with test `ci=` on `string-equal` finds `"a"` stored as `"A"`
  - [ ] 22.8.6. `make-hash-table` takes `:synchronized`, and a macro holds a table's lock for its body. Acceptance: `(make-hash-table :synchronized t)` returns a table whose synchronized predicate is true
  - [ ] 22.8.7. A function makes a random state from an integer or an octet vector seed. Acceptance: the same seed gives the same sequence in two runs, and seeds 1 and 2 give different first values
  - [ ] 22.8.8. `with-timeout` and `with-deadline`, signaling a timeout condition, and `:timeout` on waits. Acceptance: `(handler-case (with-timeout 0.1 (loop)) (timeout () :timed-out))` returns `:timed-out`
  - [ ] 22.8.9. `ext:delete-directory` takes `:recursive` and returns the directory's truename. Acceptance: it deletes a directory holding files and a subdirectory
  - [ ] 22.8.10. A function that returns the storage vector of a multidimensional array, and one that returns seconds and microseconds since the epoch. Acceptance: the storage vector of a 2 by 2 array of 1 to 4 is `#(1 2 3 4)`
- [ ] 22.9. Streams, encodings, and files
  - [ ] 22.9.1. External formats `:ascii`, `:utf-16le`, `:utf-16be`, `:utf-32le`, `:utf-32be`, `:cp1252`, and the aliases `:latin1` and `:iso-8859-1`. Acceptance: each round-trips `"café"` through a file, or signals an encoding error where the format cannot hold `é`
  - [ ] 22.9.2. An external format can be a list with `:newline` and `:replacement`. Acceptance: `'(:utf-8 :replacement #\?)` reads bytes `68 69 FF` as `"hi?"`, and `'(:utf-8 :newline :crlf)` reads `a\r\nb\r\n` as two lines `a` and `b`
  - [ ] 22.9.3. Functions that encode a string to an octet vector and decode an octet vector to a string in a given external format. Acceptance: `"café"` in UTF-8 is `#(99 97 102 195 169)`, and `#(99 97 102 233)` in Latin-1 is `"café"`
  - [ ] 22.9.4. A variable holding the default external format, used by `open` when none is given. Acceptance: binding it to `:latin-1` makes `open` read a Latin-1 file correctly
  - [ ] 22.9.5. Bivalent streams: `open` with `:element-type :default` allows both `read-byte` and `read-char`. Acceptance: reading a byte then a character from one stream returns `99` then `#\a` for a file starting `ca`
  - [ ] 22.9.6. `stream-external-format` of a binary stream returns `:latin-1`. Acceptance: it does for an `(unsigned-byte 8)` stream
  - [ ] 22.9.7. Namestrings starting with `~/` or `~user/` name a home directory. Acceptance: `(probe-file "~/")` returns the home directory, and `(pathname-directory "~/foo.txt")` is `(:absolute :home)`
  - [ ] 22.9.8. Native namestrings: functions that convert between a pathname and the operating system's file name with no wildcard parsing. Acceptance: the native name `/tmp/a*b[1].txt` round-trips unchanged
  - [ ] 22.9.9. A function that calls a function on each file or directory in a directory. Acceptance: on a directory with two files and one subdirectory, it is called three times
  - [ ] 22.9.10. `*module-provider-functions*`, `*ed-functions*` and `*muffled-warnings*`. Acceptance: a provider pushed onto the first is called by `(require "bar")`, a function on the second is called by `(ed "foo.lisp")`, and binding the third to `warning` silences `(warn "x")`
- [ ] 22.10. CLOS and the metaobject protocol
  - [ ] 22.10.1. A generic function with no applicable primary method calls `no-primary-method`, which users can specialize. Acceptance: a method on `no-primary-method` for a generic function with only a `:before` method supplies the call's value
  - [ ] 22.10.2. The metaobject protocol functions `compute-discriminating-function`, `standard-instance-access`, `funcallable-standard-instance-access`, `make-method-lambda`, `extract-lambda-list`, `extract-specializer-names`, `ensure-generic-function-using-class`, `add-direct-method`, `remove-direct-method`, and the dependent protocol `add-dependent`, `remove-dependent`, `map-dependents`, `update-dependent`. Acceptance: a generic function class whose `compute-discriminating-function` method counts calls reports 2 after two calls, and a dependent receives `update-dependent` when a method is added
  - [ ] 22.10.3. Extensible sequences: a user class can inherit from `sequence`, and `length`, `elt`, `find`, `position`, `subseq`, `reduce`, `sort` and `copy-seq` work on it through a protocol of generic functions. Acceptance: a user sequence class holding 1, 2, 3 gives the same results as SBCL for those functions
- [ ] 22.11. Foreign function interface
  - [ ] 22.11.1. C structs passed and returned by value. Acceptance: a C function returning a two-double struct gives both fields, and one taking it by value returns their sum
  - [ ] 22.11.2. Union, enum and boolean foreign types. Acceptance: a union of int and float set through the float reads `1065353216` through the int, an enum maps `:blue` to its integer, and a C function returning a one-byte boolean gives T
  - [ ] 22.11.3. C string arguments and results take an external format. Acceptance: a Latin-1 C string passes `é` as one byte
  - [ ] 22.11.4. A Lisp array of `(unsigned-byte 8)` can be passed to C in place for the length of a body. Acceptance: `memset` on such an array sets its elements
  - [ ] 22.11.5. A function returning errno after a foreign call, the same on Linux and macOS. Acceptance: after a C function sets errno to 7, it returns 7 on both
  - [ ] 22.11.6. Libraries loaded before `ext:save-image` are loaded again when the image starts. Acceptance: a `defcfun` from a loaded library works in the restarted image
  - [ ] 22.11.7. A function that unloads a library. Acceptance: after unloading, a call to one of its functions signals an error
  - [ ] 22.11.8. `defcfun` defines the function even when no loaded library has it yet, and a call signals an undefined foreign function error until one does. Acceptance: defining a missing function succeeds, the call signals, and the call works after the library loads
  - [ ] 22.11.9. No fixed limit on callbacks. Acceptance: 100 `:int` callbacks can be defined and each returns its own value when called from C
  - [ ] 22.11.10. zisp builds as a C shared library with an entry point that initializes it and one that evaluates a string. Acceptance: a C program linked against it evaluates `(+ 1 2)` and gets 3
- [ ] 22.12. Threads, timers, and sockets beyond Phases 18 and 19
  - [ ] 22.12.1. Atomic operations: compare-and-swap on a place and atomic increment. Acceptance: 8 threads each atomically increment one counter 100000 times and the counter ends at 800000
  - [ ] 22.12.2. Semaphores with signal, wait and a wait timeout. Acceptance: a thread waiting on a semaphore resumes when another signals it, and a wait with a timeout returns NIL when no one signals
  - [ ] 22.12.3. Memory barriers. Acceptance: the barrier macro returns its body's value
  - [ ] 22.12.4. Interrupting and terminating a thread. Acceptance: an interrupt that throws out of a sleeping thread ends its sleep, and a terminated thread's join reports it was aborted
  - [ ] 22.12.5. Recursive locks, a lock acquire timeout, and a deadlock condition. Acceptance: nesting a recursive lock in one thread succeeds, and two threads taking two locks in opposite order signal the deadlock condition in one of them
  - [ ] 22.12.6. Listing threads, thread names, a liveness predicate, the main thread, reading a special variable's value in another thread, and `join-thread :timeout`. Acceptance: a thread made with a name appears in the list under that name, and joining a thread that never ends with a timeout returns the default
  - [ ] 22.12.7. Timers that call a function after a delay or repeatedly. Acceptance: a timer scheduled for 0.1 seconds runs its function, checked by waiting on a semaphore it signals rather than by the clock
  - [ ] 22.12.8. A thread-safe queue and mailbox. Acceptance: one thread sends 42 to a mailbox and another receives 42
  - [ ] 22.12.9. UDP, IPv6 and Unix-domain sockets, and host name lookup. Acceptance: a UDP datagram sent to a socket on `::1` is received, a Unix-domain stream socket echoes a line, and looking up `localhost` returns a loopback address
  - [ ] 22.12.10. Socket options for address reuse, keep-alive, TCP_NODELAY and broadcast, and non-blocking mode. Acceptance: each option reads back the value set
- [ ] 22.13. Developer tools
  - [ ] 22.13.1. A per-function profiler that counts calls, time and bytes allocated for named functions. Acceptance: profiling a function called twice reports 2 calls
  - [ ] 22.13.2. A sampling profiler that runs in a normal build from Lisp, with a mode that samples allocation. Acceptance: profiling a loop that spends most of its time in one function lists that function first
  - [ ] 22.13.3. Code coverage for Lisp programs: record which forms ran and write a report. Acceptance: for a file with a function that has two branches, calling it on one branch reports one branch covered and one not
  - [ ] 22.13.4. Introspection: a function's lambda list, the file and position where a name is defined, and which functions call a function. Acceptance: the lambda list of `(defun my-fn (a &optional (b 2) &key c))` is `(a &optional (b 2) &key c)`, its definition source is the file it was loaded from, and a caller defined in that file is listed as calling it
  - [ ] 22.13.5. MD5 of a string, octet vector or file. Acceptance: the MD5 of `"abc"` is `900150983cd24fb0d6963f7d28e17f72`
  - [ ] 22.13.6. POSIX bindings for process IDs, the working directory, file status, and file descriptors. Acceptance: the process ID matches the one `ps` reports for the process, and the mode from file status of `/etc/hosts` matches `stat`
  - [ ] 22.13.7. Reading C constants and struct layouts from headers. Acceptance: the value of `O_CREAT` and the size of `struct stat` read from the system headers match what a C program compiled on the same machine prints
  - [ ] 22.13.8. `rotate-byte`. Acceptance: `(rotate-byte 3 (byte 32 0) 1)` is 8
  - [ ] 22.13.9. REPL commands and input history: listing commands, changing and printing the directory, loading and compiling files, and recalling earlier inputs by number. Acceptance: a scripted session runs each command and matches the expected output
  - [ ] 22.13.10. SIMD vector operations on x86-64 and aarch64. Acceptance: adding two vectors of four single-floats with the SIMD operations gives the element-wise sums

Phase 23: Torture Builds

- [ ] 23.1. The collector finds every heap value held in a native frame or register, and collects while native code runs. Acceptance: the full test suite passes in a torture build with native code enabled
- [ ] 23.2. A collection stops every thread at a safe point first and restarts them after. Acceptance: the full test suite passes in a torture build while 8 threads allocate in the background

---

Compliance Tracking

The ansi-test suite is roughly 720 `.lsp` files across 22 category directories. Per-phase targets, grounded in which categories are expected to pass:

| Milestone      | Categories landed (cumulative)                                                                                              | Files in scope | Target file pass rate |
| -------------- | --------------------------------------------------------------------------------------------------------------------------- | -------------: | --------------------: |
| End of Phase 1 | `reader/` parses (no eval)                                                                                                  |             17 |                   ~3% |
| End of Phase 2 | + `cons/`, `eval-and-compile/`, `data-and-control-flow/` (subset)                                                           |           ~190 |                  ~15% |
| End of Phase 3 | + macros, `setf`, `printer/`, full `symbols/`                                                                               |           ~250 |                  ~30% |
| End of Phase 4 | + strings, arrays, sequences, hash-tables, numbers, characters, packages, pathnames, streams, structures, types-and-classes |           ~600 |                  ~75% |
| End of Phase 5 | (no new categories — but suite now runs without OOM)                                                                        |           ~600 |                  ~80% |
| End of Phase 6 | + `conditions/`                                                                                                             |           ~625 |                  ~85% |
| End of Phase 7 | + `objects/`                                                                                                                |           ~680 |                  ~92% |
| End of Phase 8 | + `iteration/`                                                                                                              |           ~700 |                  ~95% |
| End of Phase 9 | (compilation — no new categories, optimization-related fixes)                                                               |           ~720 |                  ~97% |
| Stretch        | edge cases, deep MOP, format directives                                                                                     |           ~720 |                  100% |

File-pass-rate is a coarse proxy — each file contains many `(deftest)` calls, and partial failures inside a file count as failures. Real test-count percentages will track somewhat lower than file percentages. 90–95% test-count compliance is what most implementation authors consider success.

---

Threading and Other Deferrals

Threading is Phase 18. The collector's unsafe-cast audit is 9.7. Benchmarks against SBCL are Phase 17.

---

Non-Goals

- Not a Lisp dialect. Breaking the ANSI standard for ergonomic reasons is out of scope. Extensions go in a separate package.
- Not a Scheme. Lisp-1, hygienic macros, and continuations are not on this roadmap.
- Not self-hosted (yet). The implementation stays in Zig. A self-hosted compiler is a possible future, not a goal.
- Not a research vehicle. Novel GC algorithms or type systems aren't the point — proven techniques applied carefully are.
- Not Windows. Linux and macOS only. Code may happen to work on Windows, but it's not tested, supported, or accepted as a constraint on design decisions.
