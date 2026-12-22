;; Allocation past the heap's limit signals storage-condition, and the
;; session goes on. The runner gives the heap a few megabytes past what
;; it holds at the start. Every form here must evaluate to T.

(progn
  (defvar *kept* nil)
  (defun keep-conses () (loop (push (cons 1 2) *kept*)))
  t)

(eq (handler-case (keep-conses)
      (storage-condition () (setq *kept* nil) :exhausted))
    :exhausted)

(string= (handler-case (keep-conses)
           (storage-condition (c) (setq *kept* nil) (princ-to-string c)))
         "Heap exhausted.")

(eq (handler-case (make-array 100000000) (storage-condition () :exhausted)) :exhausted)

(eq (handler-case (make-string 100000000) (storage-condition () :exhausted)) :exhausted)

(eq (handler-case (expt 2 200000000) (storage-condition () :exhausted)) :exhausted)

;; A handler can make objects while what filled the heap is still held.
(string= (handler-case (keep-conses)
           (storage-condition (c) (prog1 (format nil "Caught: ~A" c) (setq *kept* nil))))
         "Caught: Heap exhausted.")

;; What the conses kept before held is reclaimed once nothing refers to
;; it, so a list as long again can be made.
(= (length (setq *kept* (make-list 100000))) 100000)
