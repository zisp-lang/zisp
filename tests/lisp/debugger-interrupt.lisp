;; SIGINT raised while a form runs enters the debugger, whose continue
;; restart resumes the form. A handler for `interactive-interrupt` takes
;; it first, and one for `error` does not.
(progn (ffi:defcfun "raise" :int (signal :int)) :defined)
(progn (raise 2) (list :resumed (+ 1 2)))
:continue
(+ 1 2)
(handler-case (progn (raise 2) (loop)) (ext:interactive-interrupt (c) (type-of c)))
(handler-case (progn (raise 2) :resumed) (error () :handled))
:continue
