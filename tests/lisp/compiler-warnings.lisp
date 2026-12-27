;; Compiles small files and lambdas and prints, for each, how many
;; warnings that are not style warnings and how many style warnings were
;; signaled, then warnings-p and failure-p. *compiler-warnings-directory*
;; names the directory the files are written to. The output SBCL gives
;; is in compiler-warnings.expected (SBCL 2.6.11).

(defun warnings-corpus-counts (thunk)
  (let ((warnings 0)
        (style-warnings 0))
    (multiple-value-bind (result warnings-p failure-p)
        (handler-bind ((warning (lambda (condition)
                                  (if (typep condition 'style-warning)
                                      (incf style-warnings)
                                      (incf warnings)))))
          (let ((*standard-output* (make-broadcast-stream))
                (*error-output* (make-broadcast-stream)))
            (funcall thunk)))
      (declare (ignore result))
      (list warnings style-warnings (and warnings-p t) (and failure-p t)))))

(defun warnings-corpus-file (name source)
  (let ((path (concatenate 'string *compiler-warnings-directory* name ".lisp")))
    (with-open-file (out path :direction :output :if-exists :supersede)
      (write-string source out))
    (format t "~A ~{~A~^ ~}~%" name
            (warnings-corpus-counts (lambda () (compile-file path))))))

(defun warnings-corpus-lambda (name form)
  (format t "~A ~{~A~^ ~}~%" name
          (warnings-corpus-counts (lambda () (compile nil form)))))

(warnings-corpus-file "undefined-function-and-variable"
                      "(defun f (x) (undefined-function-here x y))")
(warnings-corpus-file "function-defined-later-in-the-file"
                      "(defun shelf-count () (shelf-width)) (defun shelf-width () 4)")
(warnings-corpus-file "variable-defined-with-defvar"
                      "(defvar *shelf-depth* 3) (defun shelf-depth () *shelf-depth*)")
(warnings-corpus-file "assignment-to-an-undeclared-variable"
                      "(defun reset-total () (setq undeclared-total 0))")
(warnings-corpus-file "variable-declared-special-where-it-is-read"
                      "(defun read-count () (declare (special declared-count)) declared-count)")
(warnings-corpus-file "nothing-undefined"
                      "(defun add-stock (on-hand delivered) (+ on-hand delivered))")
(warnings-corpus-file "function-quoted-with-sharp-quote"
                      "(defun pick-reorder () #'undefined-reorder-rule)")
(warnings-corpus-lambda "lambda-with-undefined-function-and-variable"
                        '(lambda (x) (undefined-restock-rule x on-order)))
(warnings-corpus-lambda "lambda-with-nothing-undefined"
                        '(lambda (x) (1+ x)))
(defun warnings-corpus-unit (name thunk)
  (format t "~A ~{~A~^ ~}~%" name (warnings-corpus-counts thunk)))

(warnings-corpus-unit "unit-defining-the-function-with-setf-fdefinition"
                      (lambda ()
                        (with-compilation-unit ()
                          (compile nil '(lambda () (restock-later-a 2)))
                          (setf (fdefinition 'restock-later-a) (lambda (n) n)))))
(warnings-corpus-unit "unit-defining-the-function-with-defun"
                      (lambda ()
                        (with-compilation-unit ()
                          (compile nil '(lambda () (restock-later-b 2)))
                          (eval '(defun restock-later-b (n) n)))))
(warnings-corpus-unit "unit-defining-the-function-with-compile"
                      (lambda ()
                        (with-compilation-unit ()
                          (compile nil '(lambda () (restock-later-c 2)))
                          (compile 'restock-later-c '(lambda (n) n)))))
(warnings-corpus-unit "function-defined-before-the-call-is-compiled"
                      (lambda ()
                        (setf (fdefinition 'restock-earlier) (lambda (n) n))
                        (compile nil '(lambda () (restock-earlier 2)))))
