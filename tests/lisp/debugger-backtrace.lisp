;; Backtrace at the debugger lists the calls made at the REPL, the one a
;; tail call replaced among them.
(defun inner (x) (car x))
(defun outer () (inner 5))
(outer)
(backtrace)
:b
:abort
