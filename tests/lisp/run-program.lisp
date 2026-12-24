;;; ext:run-program runs a program, waits for it, and returns a process.

(let ((process (ext:run-program "/bin/echo" '("hi") :output :stream)))
  (and (ext:process-p process)
       (eql (ext:process-exit-code process) 0)
       (equal (read-line (ext:process-output process)) "hi")
       (eq (read-char (ext:process-output process) nil :end) :end)))

(eql (ext:process-exit-code (ext:run-program "/bin/sh" '("-c" "exit 3"))) 3)

(let ((process (ext:run-program "/bin/sh" '("-c" "printf out; printf err >&2"))))
  (and (null (ext:process-output process)) (null (ext:process-error process))))

(equal (read-line (ext:process-error (ext:run-program "/bin/sh" '("-c" "echo err >&2") :error :stream)))
       "err")

(equal (with-output-to-string (stream)
         (ext:run-program "/bin/sh" '("-c" "printf out; printf err >&2") :output stream :error stream))
       "outerr")

(equal (with-output-to-string (*standard-output*)
         (ext:run-program "/bin/echo" '("to standard output") :output t))
       (format nil "to standard output~%"))

(equal (with-output-to-string (stream)
         (ext:run-program "echo" '("searched") :search t :output stream))
       (format nil "searched~%"))

(equal (with-output-to-string (stream)
         (ext:run-program "echo" '("in /bin") :directory "/bin/" :output stream))
       (format nil "in /bin~%"))

(equal (with-output-to-string (stream)
         (ext:run-program #p"/bin/pwd" nil :directory #p"/" :output stream))
       (format nil "/~%"))

(handler-case (progn (ext:run-program "echo" nil) nil)
  (simple-error (condition) (and (search "echo" (princ-to-string condition)) t)))

(handler-case (progn (ext:run-program "/bin/echo" nil :output 5) nil)
  (type-error (condition) (eql (type-error-datum condition) 5)))

(handler-case (progn (ext:run-program "/bin/echo" nil :error "file") nil)
  (type-error (condition) (equal (type-error-datum condition) "file")))
