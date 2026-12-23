(defun sq (x) (* x x))
(step (+ (sq 2) 1))
:step
:step
:step
(step (+ (sq 2) 1))
:step
:next
(step (+ (sq 2) 1))
:step
:step
:out
(step (+ (sq 2) 1))
:continue
(step (+ (sq 2) 1))
:out
(step (+ (sq 2) 1))
:over
#<
:next
(defun none () (values))
(defun two () (values 1 2))
(step (list (multiple-value-list (two)) (multiple-value-list (none))))
:step
:step
:step
((lambda (x) (* x 2)) 3)
(step ((lambda (x) (sq x)) 3))
:step
:step
:step
(step (mapcar (lambda (x) (sq x)) '(1 2)))
:step
:next
:continue
(defun cube (x) (* x (sq x)))
(compile 'cube)
(step (cube 2))
:step
:step
(step (car (sq 2)))
:step
:next
:abort
(+ 1 2)
(step (sq 5))
:step
:step
(handler-case (cl::%step 1) (type-error () :not-a-function))
(handler-case (cl::%step) (program-error () :no-thunk))
(defun cl::%step-prompt (form level) (list form level))
(step (sq 6))
(defun cl::%step-prompt (form level) (declare (ignore form level)) :step)
(fmakunbound 'cl::%step-result)
(step (sq 7))
(fmakunbound 'cl::%step-prompt)
(step (sq 8))
