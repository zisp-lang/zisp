;;;; zisp --script scripts/standard-image.lisp OUTPUT
;;;; Compile the standard functions the boot sources define and save an
;;;; executable that starts with them compiled.

(let ((output (first ext:*command-line-arguments*))
      (failed '()))
  (do-all-symbols (name)
    (when (and (fboundp name)
               (not (macro-function name))
               (not (special-operator-p name))
               (not (typep (fdefinition name) 'compiled-function)))
      (handler-case (compile name)
        (error (condition) (push (list name condition) failed)))))
  (when failed
    (format *error-output* "~&could not compile:~%~:{  ~s: ~a~%~}" failed)
    (ext:quit 1))
  (setf ext:*command-line-arguments* nil)
  (ext:save-image output :executable t))
