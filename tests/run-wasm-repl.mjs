// Runs examples/wasm-repl/demo.lisp in zisp built for wasm32-freestanding,
// through the same examples/wasm-repl/zisp.js a page uses, and checks
// what it printed and what it logged to the console.
// Usage: node tests/run-wasm-repl.mjs zig-out/web/zisp.wasm
import { readFile } from "node:fs/promises";
import { argv, exit } from "node:process";
import "../examples/wasm-repl/zisp.js";

const logged = [];
const consoleLog = console.log;
console.log = (...items) => {
  logged.push(items.join(" "));
};

const zisp = globalThis.loadZisp(await readFile(argv[2]));
const demo = zisp.evaluate(await readFile(new URL("../examples/wasm-repl/demo.lisp", import.meta.url), "utf8"));
const before = Date.now();
const now = Number(zisp.evaluate(`(js:call "Date.now")`).output.trim());
const after = Date.now();
const checks = zisp.evaluate(`
(list (js:call "Math.max" 3 9 4)
      (js:call "String" #\\a)
      (js:call "Array.of" 1 2.5d0 "x" t :false nil)
      (js:call "JSON.parse" "{\\"a\\": [1, {\\"b\\": null}]}")
      (js:call "Number.parseInt" "12345678901234567890"))
(handler-case (js:call "not.there") (error () :signaled))
(handler-case (js:call "Math.max" 'symbol) (type-error (e) (princ-to-string e)))
(js:call "console.log" "after a failed call")
(handler-case (car 5) (type-error (e) (princ-to-string e)))
(defun first-of (x) (car x))
(compile 'first-of)
(handler-case (first-of 5) (type-error (e) (princ-to-string e)))
(handler-case (funcall (compile nil '(lambda (x) (cdr x))) 5) (type-error (e) (princ-to-string e)))
(handler-case (elt "abc" 5) (type-error (e) (princ-to-string e)))`);
const factorial = zisp.evaluate(`(defun fact (n) (if (< n 2) 1 (* n (fact (1- n)))))
(length (princ-to-string (fact 1000)))
(defun depth (n) (if (= n 0) 0 (1+ (depth (1- n)))))
(handler-case (depth 10000000) (storage-condition () :exhausted))
(fact 5)`);
const unhandled = zisp.evaluate(`(+ 1 2)
(car 5)
(js:call "console.log" "after an unhandled error")`);
console.log = consoleLog;

const lines = demo.output.trim().split("\n");
const failures = [];
function expect(label, actual, wanted) {
  if (actual !== wanted) failures.push(`${label}: got ${JSON.stringify(actual)}, wanted ${JSON.stringify(wanted)}`);
}
expect("demo evaluated", demo.ok, true);
expect("first console.log", logged[0], "hello");
expect("console.log result", lines[0], "NIL");
expect("Date.now is a time during the run", now >= before && now <= after, true);
expect("second console.log", /^fib 18 took \d+ ms$/.test(logged[1]), true);
expect("Math.max", lines[6], "9");
expect("JSON.parse object", lines[7], '(("name" . "zisp") ("tags" . #("lisp" "zig")))');
expect("thrown error", lines[8].startsWith('"JavaScript: '), true);
expect("checks evaluated", checks.ok, true);
expect("conversions", checks.output.split("\n")[0],
  '(9 "a" #(1 2.5d0 "x" T :FALSE NIL) (("a" . #(1 (("b"))))) 1.2345678901234567d19)');
expect("missing function", checks.output.split("\n")[1], ":SIGNALED");
expect("unconvertible argument", checks.output.split("\n")[2],
  '"SYMBOL is not of type (OR BOOLEAN (EQL :FALSE) CHARACTER STRING REAL LIST VECTOR)."');
expect("log after a failed call", logged[2], "after a failed call");
expect("car of a number", checks.output.split("\n")[4], '"5 is not of type LIST."');
expect("compiled car of a number", checks.output.split("\n")[7], '"5 is not of type LIST."');
expect("compiled cdr of a number", checks.output.split("\n")[8], '"5 is not of type LIST."');
expect("deep recursion into a bignum", factorial.output, "FACT\n2568\nDEPTH\n:EXHAUSTED\n120\n");
expect("unhandled error is not ok", unhandled.ok, false);
expect("unhandled error report", unhandled.output, "3\n5 is not of type LIST.\n");
expect("text after an unhandled error is unread", logged.length, 3);

if (failures.length > 0) {
  console.error(failures.join("\n"));
  console.error(demo.output);
  console.error(checks.output);
  console.error(unhandled.output);
  exit(1);
}
console.log("wasm repl: every check passed");
