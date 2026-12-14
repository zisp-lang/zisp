;; Recursion deeper than the stack allows signals storage-condition, and
;; the session goes on. Every form here must evaluate to T.

(progn (defun stack-depth (n) (if (= n 0) 0 (1+ (stack-depth (1- n))))) t)

(eq (handler-case (stack-depth 10000000) (storage-condition () :exhausted)) :exhausted)

(string= (handler-case (stack-depth 10000000) (storage-condition (c) (princ-to-string c)))
         "Control stack exhausted.")

;; A handler that runs out of stack again runs once, and the failure it
;; leaves with is the one it was given.
(let ((runs 0))
  (and (eq (handler-case
               (handler-bind ((storage-condition
                                (lambda (c) (declare (ignore c)) (incf runs) (stack-depth 10000000))))
                 (stack-depth 10000000))
             (storage-condition () :caught))
           :caught)
       (= runs 1)))

(= (stack-depth 100) 100)
