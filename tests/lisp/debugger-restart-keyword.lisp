;; A keyword naming a listed restart invokes the innermost restart of that
;; name. A keyword that names none is evaluated.
(error "Disk quota exceeded.")
:abort
(+ 1 2)
(cerror "Use the default size." "Size ~d is too large." 9000)
:continue
(+ 3 4)
(error "Outer failure.")
(error "Inner failure.")
:abort
:abort
(error "Last failure.")
:retry
:abort
(+ 5 6)
