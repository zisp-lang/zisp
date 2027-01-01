;;; The default debugger, which `invoke-debugger` runs when there is no
;;; `*debugger-hook*` and the REPL is reading from a person, and `break`.
;;;
;;; The debugger reads from `*debug-io*`, which in the REPL reads on from
;;; where the REPL's own input has got to. `:help` lists the commands it
;;; takes. Any other form is evaluated in the lexical environment of the
;;; selected call, at first the one the condition was signaled in, with
;;; its values printed. The end of the input, or input that does not
;;; read, leaves through the innermost `abort` restart.

(in-package "COMMON-LISP")

(defvar *%debug-level* 0)

;; The condition the last debugger to return was entered on, so the REPL
;; does not enter a second one for it once it unwinds to the top level.
(defvar *%debugged-condition* nil)

;; The functions between the frame that signaled and the debugger, which
;; a backtrace taken while a condition is being handled leaves out.
(defparameter *%condition-system-functions*
  '("%DEFAULT-DEBUGGER" "INVOKE-DEBUGGER" "ERROR" "CERROR" "SIGNAL" "WARN"
    "BREAK" "%UNBOUND-VARIABLE" "%DEBUG-TOP-LEVEL-FAILURE" "%INTERACTIVE-INTERRUPT"))

;; The functions a condition is signaled through, the first of which a
;; backtrace taken while one is being handled starts past.
(defparameter *%signaling-functions*
  '("ERROR" "CERROR" "SIGNAL" "WARN" "BREAK" "INVOKE-DEBUGGER"))

;; The calls a backtrace lists, innermost first, each as `(name position
;; arguments form depth)`. DEPTH counts from the outermost frame, so it
;; stays good while the debugger calls further in, and is nil for a call
;; a tail call replaced. The caller's OWN-FRAMES frames are skipped when
;; no condition is being handled.
(defun %backtrace-entries (own-frames)
  (let* ((count (%frame-count))
         (signaling (loop for index from own-frames below count
                          when (member (%frame-function-name index) *%signaling-functions*
                                       :test #'equal)
                            return index))
         (start (if signaling
                    (or (loop for index from signaling below count
                              unless (member (%frame-function-name index)
                                             *%condition-system-functions* :test #'equal)
                                return index)
                        count)
                    own-frames)))
    (loop for index from start below count
          collect (list (%frame-function-name index)
                        (%frame-position index)
                        (%frame-arguments index)
                        (%frame-form index)
                        (- count 1 index))
          append (mapcar (lambda (caller) (append caller (list nil)))
                         (%frame-tail-callers index)))))

(defun ext::backtrace ()
  "The closure calls in progress, innermost first, each as `(name
position arguments)`. The name is a string, nil for an anonymous
function, and the position is `(file line column)` for where the call was
written, nil where that was not recorded. A call that a tail call
replaced is listed after the call that replaced it, up to eight of them
per call. Taken while a condition is
being handled, from a debugger hook or the debugger, it starts at the
call that signaled."
  (mapcar (lambda (entry) (subseq entry 0 3)) (%backtrace-entries 2)))

(defun %print-frame-line (index entry stream)
  (format stream ";;   ~d: (~a~{ ~s~})" index (or (first entry) "LAMBDA") (third entry))
  (when (second entry)
    (format stream " at ~a:~d:~d" (enough-namestring (first (second entry))) (second (second entry))
            (third (second entry))))
  (terpri stream))

(defun %print-backtrace (entries stream)
  (let ((index 0))
    (dolist (entry entries)
      (%print-frame-line index entry stream)
      (setq index (1+ index)))))

(defun %print-debugger-help (stream)
  (format stream "~
;; Commands:
;;   :help        List these commands.
;;   :backtrace   Print the calls in progress, innermost first. :b for short.
;;   :frame N     Select call N of the backtrace.
;;   :locals      Print the variables of the selected call.
;;   :source      Print the form that made the selected call.
;;   :abort       Invoke the abort restart.
;;   :continue    Invoke the continue restart.
;;   :r NAME      Invoke the restart named NAME.
;;   N            Invoke the restart numbered N.
;; Any other form is evaluated with the selected call's variables in scope.
"))

(defun %print-locals (entry stream)
  (cond ((null (fifth entry))
         (format stream ";; The variables of a call a tail call replaced are not kept.~%"))
        (t
         (let ((locals (%frame-locals (- (%frame-count) 1 (fifth entry)))))
           (if locals
               (dolist (local locals)
                 (format stream ";;   ~s = ~s~%" (car local) (cdr local)))
               (format stream ";; No variables.~%"))))))

(defun %print-source (entry stream)
  (cond ((fourth entry)
         (format stream ";; ~s~%" (fourth entry)))
        (t
         (format stream ";; No source form was recorded.~%"))))

(defun %print-debugger-banner (condition restarts stream)
  (format stream "~&;; Debugger entered on ~S:~%;;   ~A~%" (type-of condition) condition)
  (if restarts
      (let ((index 0))
        (format stream ";; Restarts:~%")
        (dolist (restart restarts)
          (format stream ";;   ~d: [~a] " index (restart-name restart))
          (%print-restart-report restart stream)
          (terpri stream)
          (setq index (1+ index))))
      (format stream ";; No restarts.~%")))

(defun %debugger-prompt (level stream)
  (if (= level 1)
      (format stream "Debug> ")
      (format stream "Debug[~d]> " level))
  (finish-output stream))

(defun %restart-named (name restarts)
  (find-if (lambda (restart)
             (and (restart-name restart)
                  (string-equal (symbol-name (restart-name restart)) (symbol-name name))))
           restarts))

(defun %debugger-evaluate (form site-depth level stream)
  "Evaluate FORM with the variables of the call SITE-DEPTH frames in from
the outermost in scope and print its values. A failure in it enters a debugger one level in, whose
`abort` comes back here."
  (restart-case
      (dolist (result (multiple-value-list
                       (%frame-eval (- (%frame-count) 1 site-depth) form)))
        (format stream "~S~%" result))
    (abort ()
      :report (lambda (report-stream)
                (format report-stream "Return to debug level ~d." level))
      nil)))

(defun %default-debugger (condition)
  (let* ((*%debug-level* (1+ *%debug-level*))
         (level *%debug-level*)
         (stream *debug-io*)
         (frames (%backtrace-entries 1))
         (selected (first frames))
         (site-depth (fifth selected))
         (restarts (compute-restarts condition))
         (end (list :end)))
    (%print-debugger-banner condition restarts stream)
    (loop
      (%debugger-prompt level stream)
      (let ((input (handler-case (read stream nil end)
                     (error ()
                       (format stream "~&;; The input does not read.~%")
                       end))))
        (cond ((eq input end)
               (fresh-line stream)
               (let ((abort (find-restart 'abort condition)))
                 (when abort (invoke-restart abort)))
               (setq *%debugged-condition* condition)
               (return nil))
              ((integerp input)
               (if (and (>= input 0) (< input (length restarts)))
                   (invoke-restart-interactively (nth input restarts))
                   (format stream ";; No restart numbered ~d.~%" input)))
              ((eq input :help)
               (%print-debugger-help stream))
              ((member input '(:b :backtrace))
               (%print-backtrace frames stream))
              ((eq input :frame)
               (let ((index (read stream nil end)))
                 (if (and (integerp index) (>= index 0) (< index (length frames)))
                     (progn
                       (setq selected (nth index frames))
                       (when (fifth selected)
                         (setq site-depth (fifth selected)))
                       (%print-frame-line index selected stream))
                     (format stream ";; No call numbered ~a.~%" index))))
              ((eq input :locals)
               (%print-locals selected stream))
              ((eq input :source)
               (%print-source selected stream))
              ((eq input :r)
               (let* ((name (read stream nil end))
                      (restart (and (symbolp name) (%restart-named name restarts))))
                 (if restart
                     (invoke-restart-interactively restart)
                     (format stream ";; No restart named ~a.~%" name))))
              ((and (keywordp input) (%restart-named input restarts))
               (invoke-restart-interactively (%restart-named input restarts)))
              ((member input '(:abort :continue))
               (format stream ";; No restart named ~a.~%" input))
              (t (%debugger-evaluate input site-depth level stream)))))))

(defun %failure-report (caught)
  "The report of the condition CAUGHT stands for, or NIL when printing it
fails."
  (handler-case (princ-to-string (%coerce-caught caught))
    (error () nil)))

(defun %uncaught-context (caught)
  "The lines that follow the report of the error CAUGHT stands for when it
ends the program: the top-level form it was signaled in and the calls
in progress. NIL when it was not the error `invoke-debugger` last saw."
  (let ((uncaught *%uncaught*))
    (setq *%uncaught* nil)
    (when (and uncaught (eq (first uncaught) (%coerce-caught caught)))
      (let ((form (second uncaught))
            (entries (third uncaught)))
        (when (or form entries)
          (string-right-trim
           '(#\Newline)
           (with-output-to-string (stream)
             (when form
               (format stream "zisp: in the form at ~a:~d~%"
                       (enough-namestring (first form)) (second form)))
             (when entries
               (format stream ";; Backtrace:~%")
               (%print-backtrace entries stream)))))))))

(defun %debug-top-level-failure (caught)
  "Enter the debugger for a failure that unwound to the REPL before one
could be: a native's, or a condition re-signaled on the way out. True
unless the debugger was left through `abort`."
  (let ((condition (%coerce-caught caught)))
    (if (eq condition *%debugged-condition*)
        t
        (restart-case (progn (%default-debugger condition) t)
          (abort ()
            :report "Return to the top level."
            nil)))))

(defun break (&optional (format-control "Break") &rest format-arguments)
  "Enter the debugger without signaling, so no handler sees the
condition, and return nil once the `continue` restart is invoked."
  (with-simple-restart (continue "Return from BREAK.")
    (let ((*debugger-hook* nil))
      (invoke-debugger (make-condition 'simple-condition
                                       :format-control format-control
                                       :format-arguments format-arguments))))
  nil)

(define-condition ext::interactive-interrupt (serious-condition) ()
  (:report "Interactive interrupt."))

(defun %interactive-interrupt ()
  "Signal `interactive-interrupt` for a Ctrl-C, entering the debugger when
no handler takes it, and return nil once the `continue` restart resumes
the interrupted form."
  (with-simple-restart (continue "Resume the interrupted form.")
    (error 'ext::interactive-interrupt))
  nil)

;; The interpreter calls these for `step`.

(defun %step-indent (level stream)
  (dotimes (column (* 2 (1- level)))
    (write-char #\Space stream)))

(defun %step-prompt (form level)
  "Show FORM, the call about to be made LEVEL calls in, and return the
command read at the `Step>` prompt."
  (let ((stream *debug-io*)
        (end (list :end)))
    (%step-indent level stream)
    (format stream "~S~%" form)
    (loop
      (format stream "Step> ")
      (finish-output stream)
      (let ((input (handler-case (read stream nil end)
                     (error () nil))))
        (cond ((eq input end)
               (fresh-line stream)
               (return :continue))
              ((member input '(:step :next :out :continue))
               (return input))
              (t
               (format stream "~&;; :step goes into the call, :next runs it, :out finishes the current function, and :continue runs to the end.~%")))))))

(defun %step-result (values level)
  (let ((stream *debug-io*))
    (%step-indent level stream)
    (if values
        (format stream "=> ~{~S~^, ~}~%" values)
        (format stream "=> No values~%"))))

;; A call that signals keeps the frame that made it, so the place it was
;; signaled from stays in the backtrace even when the call is the last
;; thing a function does.
(dolist (name '(error cerror signal warn break invoke-debugger))
  (%keep-caller-frame (symbol-function name)))

(export '(break))
(export '(ext::backtrace ext::interactive-interrupt) "EXTENSIONS")

(in-package "COMMON-LISP-USER")
