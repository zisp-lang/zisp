(defun inner (count) (car count))
(block drop (unwind-protect (inner 5) (return-from drop nil)))
(print :after
