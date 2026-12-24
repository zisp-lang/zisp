(push "totals" *inventory-load-order*)

(defun inventory-value ()
  (loop for (item . count) in *units*
        sum (* count (cdr (assoc item *prices*)))))
