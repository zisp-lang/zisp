(defun inner (count) (car count))
(defun outer (count) (inner count))

(outer 5)
