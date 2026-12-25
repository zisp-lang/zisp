;; Conditions standing for a failure inside the implementation carry a
;; report naming what failed.

(progn
  (defun report-of (thunk)
    (handler-case (progn (funcall thunk) nil)
      (condition (c) (princ-to-string c))))
  (defun two-arguments (a b) (list a b))
  (defun with-optional (a &optional b) (list a b))
  (defun with-rest (a &rest more) (list a more))
  t)

;; Arithmetic errors name the call they came from, and their operation
;; and operands readers return it.
(equal (report-of (lambda () (/ 7 0))) "Division by zero in (/ 7 0).")
(equal (handler-case (/ 7 0)
         (division-by-zero (c) (list (arithmetic-error-operation c) (arithmetic-error-operands c))))
       '(/ (7 0)))
(equal (handler-case (* most-positive-double-float 10d0)
         (floating-point-overflow (c) (list (arithmetic-error-operation c) (arithmetic-error-operands c))))
       (list '* (list most-positive-double-float 10d0)))
(equal (princ-to-string (make-condition 'division-by-zero :operation 'floor :operands '(1 0)))
       "Division by zero in (FLOOR 1 0).")
(equal (princ-to-string (make-condition 'arithmetic-error)) "Arithmetic error.")

;; Stream, parse and print errors.
(equal (search "End of file on the stream"
               (report-of (lambda () (read-from-string ""))))
       0)
(equal (report-of (lambda () (parse-integer " 12x ")))
       "\" 12x \" is not an integer in radix 10: it stops at index 3.")
(let ((report (report-of (lambda () (let ((*print-readably* t)) (prin1-to-string (make-hash-table)))))))
  (eql (search " cannot be printed readably." report)
       (- (length report) (length " cannot be printed readably."))))
(equal (search "cannot be printed readably."
               (princ-to-string (make-condition 'print-not-readable :object 1)))
       (length "1 "))

;; Program errors name the function and how many arguments it takes.
(equal (report-of (lambda () (funcall #'two-arguments 1)))
       "TWO-ARGUMENTS takes 2 arguments and was given 1.")
(equal (report-of (lambda () (apply #'with-optional '(1 2 3))))
       "WITH-OPTIONAL takes 1 to 2 arguments and was given 3.")
(equal (report-of (lambda () (funcall #'with-rest)))
       "WITH-REST takes at least 1 argument and was given 0.")
(equal (report-of (lambda () (funcall (lambda (a) a))))
       "An anonymous function takes 1 argument and was given 0.")
(equal (report-of (lambda () (funcall #'car 1 2))) "CAR was given 2 arguments.")
(equal (report-of (lambda () (make-hash-table :weakness :key)))
       ":WEAKNESS is not a keyword argument MAKE-HASH-TABLE takes.")
(equal (report-of (lambda () (funcall (lambda (&key a) a) :b 1)))
       "An anonymous function cannot be called with the arguments (:B 1).")
(equal (report-of (lambda () (make-hash-table :size -1))) "-1 is not of type (INTEGER 0 *).")

;; A list that does not match a destructuring lambda list is named.
(let ((report (report-of (lambda () (destructuring-bind (a) (list 1 2) a)))))
  (or (equal report "(1 2) does not match the lambda list (A).")
      (equal report "The list being destructured is longer than its lambda list, leaving (2).")))
(let ((report (report-of (lambda () (destructuring-bind (a b) (list 1) (list a b))))))
  (or (equal report "(1) does not match the lambda list (A B).")
      (equal report "The list being destructured is shorter than its lambda list.")))

;; Index and bound errors name the value and the range it has to be in.
(equal (handler-case (elt "abc" 5)
         (type-error (c) (list (type-error-datum c) (type-error-expected-type c))))
       '(5 (integer 0 (3))))
(equal (report-of (lambda () (elt (list 1 2) 2))) "2 is not of type (INTEGER 0 (2)).")
(equal (report-of (lambda () (subseq "abc" 1 10))) "10 is not of type (INTEGER 0 3).")
(equal (report-of (lambda () (subseq "abc" 2 1))) "2 is not of type (INTEGER 0 1).")
(equal (report-of (lambda () (find 3 '(1 2 3) :start 5))) "5 is not of type (INTEGER 0 3).")
(equal (report-of (lambda () (string-upcase "abc" :start 4))) "4 is not of type (INTEGER 0 3).")
(equal (report-of (lambda () (string= "abc" "abd" :start1 2 :end1 1)))
       "2 is not of type (INTEGER 0 1).")
(equal (handler-case (open "no-such-file.lisp" :external-format :ebcdic)
         (type-error (c) (list (type-error-datum c) (type-error-expected-type c))))
       '(:ebcdic (member :utf-8 :latin-1 :default)))

;; A structure accessor given something else, and a hash table test
;; that is not a standard one.
(progn
  (defstruct report-bin label)
  (equal (report-of (lambda () (report-bin-label 5))) "5 is not of type STRUCTURE-OBJECT."))
(equal (handler-case (make-hash-table :test 'string=)
         (type-error (c) (list (type-error-datum c) (type-error-expected-type c))))
       '(string= (member eq eql equal equalp)))

;; A loop syntax error is a program-error of an exported type.
(eq (handler-case (macroexpand '(loop for)) (program-error (c) (type-of c))) 'program-error)
(equal (report-of (lambda () (macroexpand '(loop for))))
       "The LOOP form ends where a form was expected.")

;; A package error from inside the implementation names the missing
;; package, and a report reads a slot no initarg filled as nil.
(equal (report-of (lambda () (intern "A" "CONDITION-REPORTS-NO-SUCH-PACKAGE")))
       "The package CONDITION-REPORTS-NO-SUCH-PACKAGE does not exist.")
(equal (handler-case (intern "A" "CONDITION-REPORTS-NO-SUCH-PACKAGE")
         (package-error (c) (package-error-package c)))
       "CONDITION-REPORTS-NO-SUCH-PACKAGE")
(equal (mapcar (lambda (type) (princ-to-string (make-condition type)))
               '(package-error end-of-file print-not-readable))
       '("Package error on NIL." "End of file on the stream NIL." "NIL cannot be printed readably."))

;; A condition made by a program with no report prints as its type.
(equal (princ-to-string (make-condition 'program-error)) "#<PROGRAM-ERROR>")
(equal (handler-case (/ 0.0 0.0)
         (floating-point-invalid-operation (c)
           (list (arithmetic-error-operation c) (arithmetic-error-operands c) (princ-to-string c))))
       '(/ (0.0 0.0) "Invalid floating-point operation in (/ 0.0 0.0)."))
(equal (handler-case (log 0)
         (division-by-zero (c) (princ-to-string c)))
       "Division by zero in (LOG 0).")
