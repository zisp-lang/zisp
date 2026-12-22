;; The variables the debugger's :locals prints for the call that
;; signaled: outermost binding first, each name once with its innermost
;; value.

(progn
  (defmacro locals-of (form)
    `(block captured
       (let ((*debugger-hook*
               (lambda (condition hook)
                 (declare (ignore condition hook))
                 (let ((depth (fifth (first (cl::%backtrace-entries 1)))))
                   (return-from captured (cl::%frame-locals (- (cl::%frame-count) 1 depth)))))))
         ,form)))

  (defun takes-two (a b) (car (+ a b)))
  (defun shadows (x) (let ((x (* x 10))) (car x)))
  (defun binds-special (n)
    (let ((level (+ n 1)))
      (declare (special level))
      (car n)))
  (defun declares-free-special (n)
    (let ((m n))
      (declare (special never-bound-local))
      (car m)))
  (defun uses-symbol-macro (n) (symbol-macrolet ((twice (* n 2))) (car twice)))
  (defun binds-many ()
    (let ((v1 1) (v2 2) (v3 3) (v4 4) (v5 5) (v6 6) (v7 7) (v8 8) (v9 9)
          (v10 10) (v11 11) (v12 12) (v13 13) (v14 14) (v15 15) (v16 16) (v17 17))
      (car (+ v1 v2 v3 v4 v5 v6 v7 v8 v9 v10 v11 v12 v13 v14 v15 v16 v17))))
  t)

(equal (locals-of (takes-two 1 2)) '((a . 1) (b . 2)))

(equal (locals-of (shadows 3)) '((x . 30)))

(equal (locals-of (binds-special 4)) '((n . 4) (level . 5)))

(equal (locals-of (declares-free-special 6)) '((n . 6) (m . 6)))

(equal (locals-of (uses-symbol-macro 7)) '((n . 7)))

(equal (sort (mapcar #'cdr (locals-of (binds-many))) #'<)
       '(1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17))

(equal (funcall (lambda () (let ((reading 8)) (cl::%frame-locals 0)))) '((reading . 8)))

(eql (funcall (lambda () (let ((reading 8)) (cl::%frame-eval 0 '(* reading 2))))) 16)

;; Compiled functions list their named slots, and a form the debugger
;; evaluates in their frame sees them.

(progn
  (defmacro eval-at-signal (form expression)
    `(block captured
       (let ((*debugger-hook*
               (lambda (condition hook)
                 (declare (ignore condition hook))
                 (let ((depth (fifth (first (cl::%backtrace-entries 1)))))
                   (return-from captured
                     (cl::%frame-eval (- (cl::%frame-count) 1 depth) ',expression))))))
         ,form)))

  (defun compiled-two (a b) (car (+ a b)))
  (defun compiled-scaled (n) (let ((doubled (* n 2))) (car doubled)))
  (defun compiled-counter (n)
    (let ((count n))
      (flet ((bump () (setq count (+ count 1))))
        (bump)
        (car count))))
  (defun compiled-unnamed (n) (declare (optimize (debug 0))) (car n))
  (mapc #'compile '(compiled-two compiled-scaled compiled-counter compiled-unnamed))
  t)

(equal (locals-of (compiled-two 1 2)) '((a . 1) (b . 2)))

(equal (locals-of (compiled-scaled 5)) '((n . 5) (doubled . 10)))

(equal (locals-of (compiled-counter 7)) '((n . 7) (count . 8)))

(null (locals-of (compiled-unnamed 3)))

(eql (eval-at-signal (compiled-scaled 5) (+ n doubled)) 15)

(eql (eval-at-signal (compiled-counter 7) count) 8)

(eql (eval-at-signal (compiled-counter 7) (bump)) 9)
