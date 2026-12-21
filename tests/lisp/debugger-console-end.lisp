;; The end of the input in a nested debugger leaves through each abort
;; restart in turn, and the REPL then finds the end of the input too.
(error "Outer failure.")
(error "Inner failure.")
