(defun loaded-inner (x) (car x))
(defun loaded-outer () (loaded-inner 5))
(loaded-outer)
