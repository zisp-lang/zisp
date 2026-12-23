(inspect (list 1 (list 2 3) "four"))
1
0
:up
:up
:up
3
-1
:down
#<
:quit
(defstruct point x y)
(inspect (make-point :x 1 :y (list 2 3)))
1
:up
:quit
(defclass account () ((owner :initarg :owner) (balance)))
(inspect (make-instance 'account :owner "Ada"))
0
:up
1
:quit
(defvar *table* (make-hash-table))
(setf (gethash :a *table*) 1 (gethash :b *table*) (vector 7 8))
(inspect *table*)
1
1
:up
:up
:quit
(inspect '(1 2 . 3))
1
0
:quit
(defvar *limit* 10)
(inspect '*limit*)
2
:up
3
:quit
(defun area (width height) (* width height))
(inspect 'area)
3
:quit
(length (multiple-value-list (inspect 42)))
:quit
