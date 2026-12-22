;; Backtrace at the debugger lists the calls a loaded file made, with
;; the line and column where the file wrote them.
(load "tests/lisp/backtrace-load-definitions.lisp")
(mapcar (lambda (frame) (list (first frame) (rest (second frame)) (third frame))) (backtrace))
:abort
