;;; ext:run-program runs a program, waits for it or not, and returns a
;;; process.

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

(handler-case (progn (ext:run-program "/bin/echo" nil :error :file) nil)
  (type-error (condition) (eq (type-error-datum condition) :file)))

(handler-case (progn (ext:run-program "/bin/echo" nil :output :output) nil)
  (type-error (condition) (eq (type-error-datum condition) :output)))

(handler-case (progn (ext:run-program "/bin/cat" nil :input 5) nil)
  (type-error (condition) (eql (type-error-datum condition) 5)))

(handler-case (progn (ext:run-program "/bin/cat" nil :input :stream) nil)
  (simple-error (condition) (and (search "input" (princ-to-string condition)) t)))

;;; Input sent from a stream, from *standard-input*, and from nothing.

(equal (with-output-to-string (stream)
         (ext:run-program "/bin/cat" nil :input (make-string-input-stream "fed in") :output stream))
       "fed in")

(equal (with-output-to-string (stream)
         (let ((*standard-input* (make-string-input-stream "from standard input")))
           (ext:run-program "/bin/cat" nil :input t :output stream)))
       "from standard input")

(equal (with-output-to-string (stream)
         (ext:run-program "/bin/cat" nil :input (make-string-input-stream "") :output stream))
       "")

(equal (with-output-to-string (stream)
         (ext:run-program "/bin/cat" nil :output stream))
       "")

;; More input than a pipe holds reaches a program that writes it back as
;; it reads it.
(= (length (with-output-to-string (stream)
             (ext:run-program "/bin/cat" nil
                              :input (make-string-input-stream (make-string 200000 :initial-element #\x))
                              :output stream)))
   200000)

;; Input a program stops reading partway is dropped.
(eql (ext:process-exit-code
      (ext:run-program "/bin/sh" '("-c" "exit 0")
                       :input (make-string-input-stream (make-string 200000 :initial-element #\x))))
     0)

;;; Standard error sent where standard output goes.

(equal (read-line (ext:process-output
                   (ext:run-program "/bin/sh" '("-c" "printf out; printf err >&2; echo")
                                    :output :stream :error :output)))
       "outerr")

(null (ext:process-error (ext:run-program "/bin/sh" '("-c" "echo err >&2") :error :output)))

;;; Files read and added to.

(progn
  (ensure-directories-exist "zisp-run-program/")
  (with-open-file (out "zisp-run-program/input.txt" :direction :output :if-exists :supersede)
    (write-line "read from a file" out))
  (equal (with-output-to-string (stream)
           (ext:run-program "/bin/cat" '() :input "zisp-run-program/input.txt" :output stream))
         (format nil "read from a file~%")))

(progn
  (ext:run-program "/bin/echo" '("first") :output #p"zisp-run-program/output.txt")
  (ext:run-program "/bin/sh" '("-c" "echo second >&2") :error "zisp-run-program/output.txt")
  (with-open-file (in "zisp-run-program/output.txt")
    (equal (list (read-line in) (read-line in) (read-line in nil :eof))
           '("first" "second" :eof))))

(handler-case (progn (ext:run-program "/bin/cat" nil :input "zisp-run-program/missing.txt") nil)
  (simple-error (condition) (and (search "cat" (princ-to-string condition)) t)))

(progn
  (delete-file "zisp-run-program/input.txt")
  (delete-file "zisp-run-program/output.txt")
  (and (ext:delete-directory "zisp-run-program/")
       (null (probe-file "zisp-run-program/"))))

;;; A program started without waiting for it.

(let ((process (ext:run-program "/bin/cat" nil :input :stream :output :stream :wait nil)))
  (prog1 (and (integerp (ext:process-pid process))
              (plusp (ext:process-pid process))
              (eq (ext:process-status process) :running)
              (ext:process-alive-p process)
              (null (ext:process-exit-code process))
              (progn (write-line "a line sent" (ext:process-input process))
                     (finish-output (ext:process-input process))
                     (equal (read-line (ext:process-output process)) "a line sent"))
              (progn (close (ext:process-input process))
                     (eq (read-line (ext:process-output process) nil :eof) :eof))
              (eql (ext:process-wait process) 0)
              (eql (ext:process-wait process) 0)
              (equal (multiple-value-list (ext:process-status process)) '(:exited 0))
              (not (ext:process-alive-p process)))
    (ext:process-close process)))

;; Closing an input stream sends what it holds, and closing it with
;; :abort t drops it.
(let ((process (ext:run-program "/bin/cat" nil :input :stream :output :stream :wait nil)))
  (write-string "kept" (ext:process-input process))
  (close (ext:process-input process))
  (ext:process-wait process)
  (prog1 (equal (read-line (ext:process-output process)) "kept")
    (ext:process-close process)))

(let ((process (ext:run-program "/bin/cat" nil :input :stream :output :stream :wait nil)))
  (write-string "dropped" (ext:process-input process))
  (close (ext:process-input process) :abort t)
  (ext:process-wait process)
  (prog1 (eq (read-char (ext:process-output process) nil :eof) :eof)
    (ext:process-close process)))

;; Writing to a program that has ended is an error.
(let ((process (ext:run-program "/bin/sh" '("-c" "exit 0") :input :stream :wait nil)))
  (ext:process-wait process)
  (write-line "too late" (ext:process-input process))
  (prog1 (handler-case (progn (finish-output (ext:process-input process)) nil)
           (stream-error (condition)
             (and (eq (stream-error-stream condition) (ext:process-input process))
                  (search "closed its input" (princ-to-string condition))
                  t)))
    (close (ext:process-input process) :abort t)))

(let ((process (ext:run-program "/bin/sh" '("-c" "exit 0") :input :stream :wait nil)))
  (ext:process-wait process)
  (write-line "too late" (ext:process-input process))
  (handler-case (progn (ext:process-close process) nil)
    (stream-error () t)))

;; Output sent to a stream arrives when process-wait runs.
(let* ((text (make-string-output-stream))
       (process (ext:run-program "/bin/echo" '("delivered") :output text :error text :wait nil)))
  (and (equal (get-output-stream-string text) "")
       (eql (ext:process-wait process) 0)
       (equal (get-output-stream-string text) (format nil "delivered~%"))))

(let ((process (ext:run-program "/bin/sh" '("-c" "echo err >&2") :error :stream :wait nil)))
  (ext:process-wait process)
  (prog1 (equal (read-line (ext:process-error process)) "err")
    (ext:process-close process)))

;; listen says whether a pipe has something to read.
(let ((process (ext:run-program "/bin/sleep" '("10") :output :stream :wait nil)))
  (prog1 (null (listen (ext:process-output process)))
    (ext:process-kill process)
    (ext:process-wait process)
    (ext:process-close process)))

(let ((process (ext:run-program "/bin/echo" '("x") :output :stream :wait nil)))
  (ext:process-wait process)
  (prog1 (and (listen (ext:process-output process))
              (equal (read-line (ext:process-output process)) "x")
              (null (listen (ext:process-output process))))
    (ext:process-close process)))

;; read takes forms from a pipe.
(let ((process (ext:run-program "/bin/echo" '("(1 2) three") :output :stream :wait nil)))
  (prog1 (and (equal (read (ext:process-output process)) '(1 2))
              (eq (read (ext:process-output process)) 'three)
              (eq (read (ext:process-output process) nil :eof) :eof))
    (ext:process-wait process)
    (ext:process-close process)))

;; A character whose bytes arrive apart is read whole.
(let ((process (ext:run-program "/bin/sh" '("-c" "printf '\\303'; sleep 0.2; printf '\\251\\342\\202'; sleep 0.2; printf '\\254'")
                                :output :stream :wait nil)))
  (prog1 (and (eql (read-char (ext:process-output process)) (code-char 233))
              (eql (read-char (ext:process-output process)) (code-char 8364))
              (eq (read-char (ext:process-output process) nil :eof) :eof))
    (ext:process-wait process)
    (ext:process-close process)))

(let ((process (ext:run-program "/bin/sh" '("-c" "printf '\\377'") :output :stream :wait nil)))
  (ext:process-wait process)
  (prog1 (handler-case (progn (read-char (ext:process-output process)) nil)
           (error () t))
    (ext:process-close process)))

(let ((process (ext:run-program "/bin/sh" '("-c" "printf '\\200\\200\\200'") :output :stream :wait nil)))
  (ext:process-wait process)
  (prog1 (handler-case (progn (read-char (ext:process-output process)) nil)
           (error () t))
    (ext:process-close process)))

;;; Signals.

(let ((process (ext:run-program "/bin/sleep" '("10") :wait nil)))
  (and (eq (ext:process-kill process) t)
       (eql (ext:process-wait process) 143)
       (equal (multiple-value-list (ext:process-status process)) '(:signaled 15))
       (null (ext:process-kill process))))

(let ((process (ext:run-program "/bin/sleep" '("10") :wait nil)))
  (ext:process-kill process 9)
  (eql (ext:process-wait process) 137))

;;; The natives under them.

(null (cl::%process-kill 999999999 15))

(handler-case (progn (cl::%process-reap 1) nil) (error () t))
(handler-case (progn (cl::%process-poll 1) nil) (error () t))
(handler-case (progn (cl::%process-poll -1) nil) (type-error () t))
(handler-case (progn (cl::%process-kill 1 0) nil) (type-error () t))
(equal (multiple-value-list (cl::%process-pump nil nil nil nil)) '(nil nil))
(handler-case (progn (cl::%process-pump "x" nil nil nil) nil) (error () t))
(handler-case (progn (cl::%process-launch "/bin/echo" nil "." 5 nil nil) nil) (error () t))
(handler-case (progn (cl::%process-launch "/bin/echo" nil "." :output nil nil) nil) (error () t))
(handler-case (progn (cl::%make-pipe-stream nil :input) nil) (error () t))
(handler-case (progn (cl::%make-pipe-stream 0 :both) nil) (error () t))

(every (lambda (call) (handler-case (progn (apply (car call) (cdr call)) nil) (program-error () t)))
       (list (list 'cl::%process-launch) (list 'cl::%process-poll) (list 'cl::%process-reap)
             (list 'cl::%process-pump) (list 'cl::%process-kill 1) (list 'cl::%make-pipe-stream 0)))
