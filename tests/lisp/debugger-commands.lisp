;; The debugger commands, run after an error two calls deep in a loaded
;; file, and :abort back to the top level.
(load "tests/lisp/debugger-commands-definitions.lisp")
:help
:backtrace
:locals
:source
:frame 1
:locals
:source
doubled
:frame 2
:locals
:source
:frame 3
:locals
:frame 5
:source
:frame 9
:continue
:abort
(defun commands-checked (n) (cerror "Use ~d anyway." "Check of ~d failed." n n) n)
(commands-checked 3)
:continue
