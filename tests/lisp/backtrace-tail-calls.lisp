;; A call that a tail call replaced is listed after the call that
;; replaced it, with its arguments and where it was written, up to eight
;; of them for one call.

(progn
  (defmacro backtrace-of (form)
    `(block captured
       (let ((*debugger-hook* (lambda (condition hook)
                                (declare (ignore condition hook))
                                (return-from captured (backtrace)))))
         ,form)))

  (defun last-step (x) (car x))
  (defun middle-step (x) (last-step (+ x 1)))
  (defun first-step (x) (middle-step (* x 2)))

  (defun spin (n)
    (if (= n 0)
        (error "Done spinning.")
        (spin (1- n))))

  (defun bound-step (x) (let ((y x)) (car y)))
  (defun returns-by-tail-call (x) (identity-step x))
  (defun identity-step (x) x)
  (defun descend (n) (error "Reached ~d." n))
  t)

(equal (backtrace-of (first-step 3))
       '(("LAST-STEP" ("backtrace-tail-calls.lisp" 14 26) (7))
         ("MIDDLE-STEP" ("backtrace-tail-calls.lisp" 15 25) (6))
         ("FIRST-STEP" ("backtrace-tail-calls.lisp" 28 22) (3))))

(equal (mapcar #'third (backtrace-of (spin 20)))
       '((0) (1) (2) (3) (4) (5) (6) (7) (8)))

(equal (mapcar #'first (backtrace-of (bound-step 5)))
       '("BOUND-STEP"))

(equal (backtrace-of (list (returns-by-tail-call 1) (descend 1)))
       '(("DESCEND" ("backtrace-tail-calls.lisp" 39 53) (1))))

(null (backtrace-of (car 7)))
