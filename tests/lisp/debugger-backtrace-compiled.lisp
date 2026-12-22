;; Compiled calls keep the call a tail call replaced too, with its
;; arguments, across a collection that moves them.
(setq ext:*evaluator-mode* :compile)
(defun inner (x) (car x))
(defun outer () (inner 5))
(outer)
:b
:abort
(defun load-it () (load "tests/lisp/backtrace-collected-arguments.lisp") t)
(defun hold (kept) (load-it))
(hold (list 1 2))
