;; SIGINT raised inside a compiled loop enters the debugger at the loop's
;; next pass. The continue restart resumes the loop, and abort leaves it.
(defvar *raise* (cl::%foreign-symbol-address "raise"))
(defvar *passes* 0)
(funcall (compile nil '(lambda ()
                        (loop while (< *passes* 2)
                              do (incf *passes*)
                                 (cl::%foreign-call *raise* :int '(:int) (list 2)))
                        *passes*)))
:continue
:continue
(funcall (compile nil '(lambda () (loop (cl::%foreign-call *raise* :int '(:int) (list 2))))))
:abort
(+ 1 2)
