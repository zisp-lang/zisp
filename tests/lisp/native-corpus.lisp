;; Every form here must evaluate to T. Each one compiles functions to
;; machine code, with ext:*native-code* bound, and checks what calling
;; them does.

(progn
  (defun native-corpus-define (name lambda)
    (let ((ext:*native-code* t))
      (compile name lambda))
    (cl::%native-function-p (fdefinition name)))
  (defun native-corpus-car (x) (car x))
  (defun native-corpus-two (x) (values x 2))
  (defun native-corpus-collect () (gc) (make-list 1000) nil)
  (defun native-corpus-pair (a b) (cons a b))
  (defun native-corpus-throw (x) (throw 'native-tag x))
  (defvar *native-corpus-exit* nil)
  (defun native-corpus-exit (x) (funcall *native-corpus-exit* x))
  (defun native-corpus-names ()
    (list (cl::%frame-function-name 0) (cl::%frame-function-name 1)
          (first (first (cl::%frame-tail-callers 1)))))
  (compile 'native-corpus-car)
  (compile 'native-corpus-two)
  t)

;; calls to global functions
(native-corpus-define 'native-tak
                      '(lambda (x y z)
                        (if (not (< y x))
                            z
                            (native-tak (native-tak (1- x) y z)
                                        (native-tak (1- y) z x)
                                        (native-tak (1- z) x y)))))
(eql (native-tak 18 12 6) 7)
(= (native-tak 18.0 12 6) 7)
(native-corpus-define 'native-merge
                      '(lambda (x y) (not (if (< x 0) (native-corpus-car y) y))))
(equal (list (native-merge -1 '(nil)) (native-merge 1 nil) (native-merge 1 2)) '(t t nil))
(native-corpus-define 'native-caller '(lambda (x) (+ (native-corpus-car x) 1)))
(eql (native-caller '(4)) 5)
(native-corpus-define 'native-mv-tail '(lambda (x) (native-corpus-two x)))
(equal (multiple-value-list (native-mv-tail 1)) '(1 2))
(native-corpus-define 'native-primary '(lambda (x) (+ (native-mv-tail x) 10)))
(eql (native-primary 1) 11)
(native-corpus-define 'native-too-few '(lambda () (native-tak 1)))
(eq (handler-case (native-too-few) (program-error () :program-error)) :program-error)
(native-corpus-define 'native-undefined '(lambda () (native-corpus-undefined-function 1)))
(eq (handler-case (native-undefined) (undefined-function () :undefined)) :undefined)

;; called from bytecode
(eql (funcall (compile nil '(lambda (x) (car (list (native-tak x 5 2))))) 3) 2)
(equal (funcall (compile nil '(lambda (x) (multiple-value-list (native-tak x 5 2)))) 3) '(2))
(equal (funcall (compile nil '(lambda (x) (multiple-value-list (native-mv-tail x)))) 3) '(3 2))
(eql (funcall (compile nil '(lambda (x) (car '(1)) (native-tak x 5 2))) 3) 2)
(equal (multiple-value-list (funcall (compile nil '(lambda (x) (car '(1)) (native-mv-tail x))) 3)) '(3 2))
(eq (handler-case (funcall (compile nil '(lambda () (car (list (native-caller '(a)))))))
      (type-error () :type-error))
    :type-error)

;; arithmetic
(native-corpus-define 'native-add '(lambda (x y) (+ x y)))
(eql (native-add 2 3) 5)
(eql (native-add most-positive-fixnum 1) (1+ most-positive-fixnum))
(eql (native-add 1 1.5) 2.5)
(eql (native-add 1/2 1/3) 5/6)
(eq (handler-case (native-add 1 'a) (type-error () :type-error)) :type-error)
(native-corpus-define 'native-sub '(lambda (x y) (- x y)))
(eql (native-sub 2 3) -1)
(eql (native-sub most-negative-fixnum 1) (1- most-negative-fixnum))
(eql (native-sub 2.5 1) 1.5)
(native-corpus-define 'native-mul '(lambda (x y) (* x y)))
(eql (native-mul 6 7) 42)
(eql (native-mul -3 5) -15)
(eql (native-mul most-positive-fixnum 2) (+ most-positive-fixnum most-positive-fixnum))
(eql (native-mul 2 0.5) 1.0)
(native-corpus-define 'native-inc '(lambda (x) (1+ x)))
(eql (native-inc 41) 42)
(eql (native-inc most-positive-fixnum) (+ most-positive-fixnum 1))
(eql (native-inc 0.5) 1.5)
(native-corpus-define 'native-dec '(lambda (x) (1- x)))
(eql (native-dec 43) 42)
(eql (native-dec most-negative-fixnum) (- most-negative-fixnum 1))
(eql (native-dec 1.5) 0.5)
(native-corpus-define 'native-fixnum-arithmetic
                      '(lambda (x y)
                        (declare (fixnum x y) (optimize (safety 0)))
                        (+ (- (* x y) y) (1+ x) (1- y))))
(eql (native-fixnum-arithmetic 3 4) 15)
(eql (native-fixnum-arithmetic most-positive-fixnum 2)
     (+ (- (* most-positive-fixnum 2) 2) (1+ most-positive-fixnum) 1))
(native-corpus-define 'native-bounded-arithmetic
                      '(lambda (x y)
                        (declare (type (integer 0 1000) x y) (optimize (safety 0)))
                        (+ (- (* x y) y) (1+ x) (1- y))))
(eql (native-bounded-arithmetic 3 4) 15)
(eql (native-bounded-arithmetic 1000 1000) 1001000)
(native-corpus-define 'native-fixnum-dec
                      '(lambda (x) (declare (fixnum x) (optimize (safety 0))) (1- x)))
(eql (native-fixnum-dec most-negative-fixnum) (1- most-negative-fixnum))
(native-corpus-define 'native-fixnum-sub
                      '(lambda (x y) (declare (fixnum x y) (optimize (safety 0))) (- x y)))
(eql (native-fixnum-sub most-negative-fixnum 1) (1- most-negative-fixnum))

;; comparisons, as values and as tests
(native-corpus-define 'native-less '(lambda (x y) (< x y)))
(equal (list (native-less 1 2) (native-less 2 1) (native-less 1.0 2) (native-less 2 1.5)) '(t nil t nil))
(native-corpus-define 'native-greater '(lambda (x y) (> x y)))
(equal (list (native-greater 2 1) (native-greater 1 2) (native-greater 2.5 1)) '(t nil t))
(native-corpus-define 'native-at-most '(lambda (x y) (<= x y)))
(equal (list (native-at-most 1 1) (native-at-most 2 1) (native-at-most 1 1.5)) '(t nil t))
(native-corpus-define 'native-at-least '(lambda (x y) (>= x y)))
(equal (list (native-at-least 1 1) (native-at-least 1 2) (native-at-least 1.5 1)) '(t nil t))
(native-corpus-define 'native-equal '(lambda (x y) (= x y)))
(equal (list (native-equal 1 1) (native-equal 1 2) (native-equal 1 1.0)) '(t nil t))
(native-corpus-define 'native-eq '(lambda (x y) (eq x y)))
(equal (list (native-eq 'a 'a) (native-eq 'a 'b)) '(t nil))
(native-corpus-define 'native-not '(lambda (x) (not x)))
(equal (list (native-not nil) (native-not 3)) '(t nil))
(native-corpus-define 'native-fixnum-compare
                      '(lambda (x y)
                        (declare (fixnum x y) (optimize (safety 0)))
                        (native-corpus-list5 (< x y) (> x y) (<= x y) (>= x y) (= x y))))
(progn (defun native-corpus-list5 (a b c d e) (list a b c d e)) t)
(equal (native-fixnum-compare 1 2) '(t nil t nil nil))
(equal (native-fixnum-compare 2 2) '(nil nil t t t))
(native-corpus-define 'native-test '(lambda (x) (if x 1 2)))
(equal (list (native-test t) (native-test nil)) '(1 2))
(native-corpus-define 'native-test-not '(lambda (x) (if (not x) 1 2)))
(equal (list (native-test-not t) (native-test-not nil)) '(2 1))
(native-corpus-define 'native-test-less '(lambda (x y) (if (< x y) 1 2)))
(equal (list (native-test-less 1 2) (native-test-less 2 1) (native-test-less 1.0 2) (native-test-less 2.0 1)) '(1 2 1 2))
(native-corpus-define 'native-test-not-less '(lambda (x y) (if (not (< x y)) 1 2)))
(equal (list (native-test-not-less 1 2) (native-test-not-less 2 1) (native-test-not-less 1.0 2) (native-test-not-less 2.0 1)) '(2 1 2 1))
(native-corpus-define 'native-test-eq '(lambda (x y) (if (eq x y) 1 2)))
(equal (list (native-test-eq 'a 'a) (native-test-eq 'a 'b)) '(1 2))
(native-corpus-define 'native-test-not-in-entry
                      '(lambda (x y) (native-corpus-car '(1)) (if (not (= x y)) 1 2)))
(equal (list (native-test-not-in-entry 1 2) (native-test-not-in-entry 1 1)) '(1 2))

;; variables, loops and phis
(native-corpus-define 'native-fib
                      '(lambda (n) (do ((i 0 (1+ i)) (a 0 b) (b 1 (+ a b))) ((= i n) a))))
(eql (native-fib 10) 55)
(eql (native-fib 100) 354224848179261915075)
(native-corpus-define 'native-fib-calls
                      '(lambda (n) (do ((i 0 (1+ i)) (a 0 b) (b 1 (native-add a b))) ((= i n) a))))
(eql (native-fib-calls 100) 354224848179261915075)
(native-corpus-define 'native-when
                      '(lambda (x) (let ((a 5)) (when (< x 0) (setq a 7)) (+ a 1))))
(equal (list (native-when -1) (native-when 1)) '(8 6))
(native-corpus-define 'native-unless
                      '(lambda (x) (let ((a 5)) (unless (< x 0) (setq a 7)) (+ a 1))))
(equal (list (native-unless -1) (native-unless 1)) '(6 8))
(native-corpus-define 'native-many
                      '(lambda (x)
                        (let ((a (+ x 1)) (b (+ x 2)) (c (+ x 3)) (d (+ x 4)) (e (+ x 5))
                              (f (+ x 6)) (g (+ x 7)) (h (+ x 8)) (i (+ x 9)) (j (+ x 10))
                              (k (+ x 11)) (l (+ x 12)) (m (+ x 13)) (n (+ x 14)) (o (+ x 15)))
                          (+ o (+ n (+ m (+ l (+ k (+ j (+ i (+ h (+ g (+ f (+ e (+ d (+ c (+ b a)))))))))))))))))
(eql (native-many 0) 120)
(eql (native-many 0.5) 127.5)
(native-corpus-define 'native-kept
                      '(lambda (x y) (let ((a (+ x 1)) (b (+ x 2))) (+ (+ y 1) (+ a b)))))
(eql (native-kept 1 1.5) 7.5)

;; constants
(native-corpus-define 'native-constant '(lambda (x) (if x '(1 2 3) "text")))
(progn (gc) (and (equal (native-constant t) '(1 2 3)) (equal (native-constant nil) "text")))
(native-corpus-define 'native-small-constants '(lambda () (native-corpus-list5 -1 #\a :key 1.5 12345678901)))
(equal (native-small-constants) '(-1 #\a :key 1.5 12345678901))

;; a collection inside a call keeps what the native frame holds
(native-corpus-define 'native-held-across-call
                      '(lambda (x) (let ((y (native-corpus-car x))) (native-corpus-collect) y)))
(equal (native-held-across-call (list (list 1 2 3))) '(1 2 3))
(native-corpus-define 'native-held-across-slow-path
                      '(lambda (x big) (let ((y (native-corpus-car x))) (native-corpus-pair (+ big big) y))))
(equal (native-held-across-slow-path (list (list 1 2 3)) most-positive-fixnum)
       (cons (* 2 most-positive-fixnum) '(1 2 3)))

;; non-local exits pass through native frames
(native-corpus-define 'native-throw-deep
                      '(lambda (n) (if (= n 0) (native-corpus-throw 7) (+ 1 (native-throw-deep (- n 1))))))
(eql (catch 'native-tag (native-throw-deep 50)) 7)
(native-corpus-define 'native-exit-deep
                      '(lambda (n) (if (= n 0) (native-corpus-exit 7) (+ 1 (native-exit-deep (- n 1))))))
(eql (block out
       (let ((*native-corpus-exit* (lambda (x) (return-from out (* x 2)))))
         (native-exit-deep 30)))
     14)
(let ((seen 0))
  (tagbody
     (let ((*native-corpus-exit* (lambda (x) (setq seen x) (go done))))
       (native-exit-deep 10))
   done)
  (eql seen 7))
(eq (handler-case (let ((*native-corpus-exit* (lambda (x) (error "Stopped at ~d." x))))
                    (native-exit-deep 20))
      (simple-error () :caught))
    :caught)
(let ((cleaned nil))
  (and (eql (catch 'native-tag (unwind-protect (native-throw-deep 5) (setq cleaned t))) 7)
       cleaned))
(eql (native-tak 18 12 6) 7)

;; catch and throw in native code
(native-corpus-define 'native-ctak
                      '(lambda (x y z)
                        (if (not (< y x))
                            (throw 'native-ctak z)
                            (native-ctak (catch 'native-ctak (native-ctak (1- x) y z))
                                         (catch 'native-ctak (native-ctak (1- y) z x))
                                         (catch 'native-ctak (native-ctak (1- z) x y))))))
(eql (catch 'native-ctak (native-ctak 18 12 6)) 7)
(native-corpus-define 'native-catch-other '(lambda (x) (list (catch 'native-other (native-corpus-throw x)))))
(and (eql (catch 'native-tag (native-catch-other 3)) 3)
     (eq (handler-case (throw 'native-other 1) (control-error () :no-catch)) :no-catch))
(native-corpus-define 'native-catch-car '(lambda (x) (list (catch 'native-tag (car x)))))
(and (equal (native-catch-car '(1)) '(1))
     (eq (handler-case (native-catch-car 5) (type-error () :type-error)) :type-error)
     (equal (handler-bind ((type-error (lambda (c) (declare (ignore c)) (throw 'native-tag :landed))))
              (native-catch-car 5))
            '(:landed)))
(native-corpus-define 'native-throw-missing '(lambda (x) (throw 'native-missing x)))
(eq (handler-case (native-throw-missing 1) (control-error () :no-catch)) :no-catch)
(native-corpus-define 'native-catch-effect '(lambda (x) (catch 'native-tag (native-corpus-throw (1+ x))) x))
(eql (native-catch-effect 4) 4)
(native-corpus-define 'native-catch-nested
                      '(lambda (x) (list (catch 'native-outer (list (catch 'native-inner (throw 'native-outer x)))))))
(equal (native-catch-nested 2) '(2))
(native-corpus-define 'native-catch-loop
                      '(lambda (n) (let ((sum 0))
                                     (dotimes (i n sum)
                                       (setq sum (+ sum (catch 'native-tag (if (evenp i) (throw 'native-tag i) 0))))))))
(eql (native-catch-loop 10) 20)

;; a tail call to native code replaces the caller's frame
(native-corpus-define 'native-tail-b '(lambda (x) (native-corpus-pair (native-corpus-names) x)))
(native-corpus-define 'native-tail-a '(lambda (x) (native-tail-b x)))
(equal (funcall (let ((ext:*native-code* nil)) (compile nil '(lambda () (car (native-tail-a 1))))))
       '("NATIVE-CORPUS-NAMES" "NATIVE-TAIL-B" "NATIVE-TAIL-A"))
(native-corpus-define 'native-count '(lambda (n acc) (if (= n 0) acc (native-count (1- n) (1+ acc)))))
(eql (native-count 1000000 0) 1000000)
(native-corpus-define 'native-even '(lambda (n) (if (= n 0) t (native-odd (1- n)))))
(native-corpus-define 'native-odd '(lambda (n) (if (= n 0) nil (native-even (1- n)))))
(eq (native-even 1000001) nil)
(native-corpus-define 'native-tail-target '(lambda () 42))
(native-corpus-define 'native-tail-zero '(lambda () (native-tail-target)))
(eql (native-tail-zero) 42)

;; running out of stack
(native-corpus-define 'native-deep '(lambda (n) (if (= n 0) 0 (+ 1 (native-deep (- n 1))))))
(eql (native-deep 1000) 1000)
(eq (handler-case (native-deep 100000000) (storage-condition () :exhausted)) :exhausted)

;; lists
(native-corpus-define 'native-first-rest '(lambda (x) (cons (car x) (cdr x))))
(equal (native-first-rest '(1 2 3)) '(1 2 3))
(equal (native-first-rest nil) '(nil))
(eq (handler-case (native-first-rest 5) (type-error () :type-error)) :type-error)
(native-corpus-define 'native-sum-list
                      '(lambda (l n) (if (eq l nil) n (native-sum-list (cdr l) (+ n (car l))))))
(eql (native-sum-list '(1 2 3 4) 0) 10)
(native-corpus-define 'native-build '(lambda (n acc) (if (= n 0) acc (native-build (1- n) (cons n acc)))))
(equal (native-build 5 nil) '(1 2 3 4 5))
(eql (length (native-build 100000 nil)) 100000)
(native-corpus-define 'native-held-across-cons
                      '(lambda (x y) (let ((a (cons x x))) (cons (cons y y) a))))
(equal (native-held-across-cons 1 2) '((2 . 2) 1 . 1))

;; type checks
(native-corpus-define 'native-check-fixnum '(lambda (x) (declare (fixnum x)) (1+ x)))
(eql (native-check-fixnum 41) 42)
(eq (handler-case (native-check-fixnum 'a) (type-error () :type-error)) :type-error)
(native-corpus-define 'native-check-single-float '(lambda (x) (declare (single-float x)) x))
(eql (native-check-single-float 1.5) 1.5)
(eq (handler-case (native-check-single-float 1) (type-error () :type-error)) :type-error)
(native-corpus-define 'native-check-cons '(lambda (x) (declare (type cons x)) (car x)))
(eql (native-check-cons '(4)) 4)
(eq (handler-case (native-check-cons nil) (type-error () :type-error)) :type-error)
(native-corpus-define 'native-check-list '(lambda (x) (declare (type list x)) x))
(equal (list (native-check-list nil) (native-check-list '(2))) '(nil (2)))
(eq (handler-case (native-check-list 3) (type-error () :type-error)) :type-error)
(native-corpus-define 'native-check-range '(lambda (x) (declare (type (integer 0 10) x)) x))
(eql (native-check-range 5) 5)
(eq (handler-case (native-check-range 11) (type-error () :type-error)) :type-error)
(native-corpus-define 'native-check-string '(lambda (x) (declare (type string x)) x))
(equal (native-check-string "text") "text")
(eq (handler-case (native-check-string 'text) (type-error () :type-error)) :type-error)

;; global variables and functions
(progn (defvar *native-corpus-count* 0) (defvar *native-corpus-unset*) t)
(native-corpus-define 'native-bump '(lambda () (setq *native-corpus-count* (1+ *native-corpus-count*))))
(progn (native-bump) (native-bump) (eql *native-corpus-count* 2))
(native-corpus-define 'native-read-unset '(lambda () *native-corpus-unset*))
(eq (handler-case (native-read-unset) (unbound-variable () :unbound)) :unbound)
(eql (let ((*native-corpus-unset* 5)) (native-read-unset)) 5)
(native-corpus-define 'native-function-of '(lambda () #'native-corpus-pair))
(eq (native-function-of) #'native-corpus-pair)
(native-corpus-define 'native-missing-function '(lambda () #'native-corpus-missing-function))
(eq (handler-case (native-missing-function) (undefined-function () :undefined)) :undefined)

;; lists made inline from the heap's cons window
(native-corpus-define 'native-list '(lambda (a b) (list a (list* b a) (list))))
(equal (native-list 1 2) '(1 (2 . 1) nil))
(native-corpus-define 'native-many-conses '(lambda (n) (let ((made nil)) (dotimes (i n) (setq made (cons i made))) made)))
(let ((made (native-many-conses 300000))) (and (eql (length made) 300000) (eql (car made) 299999) (eql (car (last made)) 0)))

;; a binding of the values of one form reads the form's values
(native-corpus-define 'native-set-svref '(lambda (v i x) (setf (svref v i) x)))
(let ((v (vector 1 2))) (and (eql (native-set-svref v 1 9) 9) (equalp v #(1 9))))
(native-corpus-define 'native-bind-one '(lambda (x) (multiple-value-bind (a b) x (cons a b))))
(equal (native-bind-one 3) '(3))
(native-corpus-define 'native-bind-values '(lambda (x y) (multiple-value-bind (a b c) (values x y) (list a b c))))
(equal (native-bind-values 1 2) '(1 2 nil))
(native-corpus-define 'native-first-value '(lambda (x y) (cons (values x y) (values))))
(equal (native-first-value 1 2) '(1))

;; single-float arithmetic and comparisons on declared floats
(native-corpus-define 'native-float-arithmetic '(lambda (x y) (declare (single-float x y)) (list (+ x y) (- x y) (* x y) (+ x 1.5))))
(equal (native-float-arithmetic 2.0 0.5) '(2.5 1.5 1.0 3.5))
(native-corpus-define 'native-float-add '(lambda (x y) (declare (single-float x y)) (+ x y)))
(eq (handler-case (native-float-add most-positive-single-float most-positive-single-float) (floating-point-overflow () 'overflow)) 'overflow)
(native-corpus-define 'native-float-multiply '(lambda (x y) (declare (single-float x y)) (* x y)))
(eq (handler-case (native-float-multiply 1e-30 1e-30) (floating-point-underflow () 'underflow)) 'underflow)
(equal (list (native-float-multiply 0.0 5.0) (native-float-multiply 5.0 -0.0) (native-float-multiply 3.0 2.0)) '(0.0 -0.0 6.0))
(native-corpus-define 'native-float-compare '(lambda (x y) (declare (single-float x y)) (list (< x y) (> x y) (<= x y) (>= x y) (= x y))))
(equal (list (native-float-compare 1.0 2.0) (native-float-compare 2.0 2.0) (native-float-compare 3.0 2.0))
       '((t nil t nil nil) (nil nil t t t) (nil t nil t nil)))

;; elements of vectors read and written inline, and through the function otherwise
(native-corpus-define 'native-aref '(lambda (a i) (aref a i)))
(let ((v (vector 1 2 3)))
  (equal (list (native-aref v 2) (native-aref "abc" 1) (native-aref (make-array 2 :displaced-to v :displaced-index-offset 1) 0))
         '(3 #\b 2)))
(equal (mapcar (lambda (args) (handler-case (apply #'native-aref args) (error (c) (type-of c))))
               (list (list (vector 1) 1) (list (vector 1) -1) (list (vector 1) 'x) (list 5 0) (list (make-hash-table) 0) (list (make-array '(2 2)) 0)))
       '(type-error type-error type-error type-error type-error program-error))
(native-corpus-define 'native-set-aref '(lambda (a i x) (setf (aref a i) x)))
(let ((v (make-array 4 :initial-element 0)) (bits (make-array 2 :element-type 'bit :initial-element 0)))
  (and (eql (native-set-aref v 0 5) 5) (equal (native-set-aref v 1 '(1)) '(1)) (equal (native-set-aref v 2 "s") "s")
       (eql (native-set-aref bits 1 1) 1) (equalp v #(5 (1) "s" 0)) (equalp bits #*01)))
(native-corpus-define 'native-svref '(lambda (v i) (svref v i)))
(and (eql (native-svref (vector 4 5) 1) 5)
     (eq (handler-case (native-svref (make-array 2 :adjustable t) 0) (type-error () 'not-simple)) 'not-simple))
(native-corpus-define 'native-copy-element '(lambda (v i j) (setf (svref v i) (svref v j))))
(let ((v (vector 1 2))) (and (eql (native-copy-element v 0 1) 2) (equalp v #(2 2))))
(native-corpus-define 'native-float-array-sum '(lambda (a) (declare (type (simple-array single-float (*)) a)) (+ (aref a 0) (aref a 1))))
(and (eql (native-float-array-sum (make-array 2 :element-type 'single-float :initial-element 1.5)) 3.0)
     (eq (handler-case (native-float-array-sum (vector 1 2)) (type-error () 'not-float)) 'not-float))

;; funcall of a function value, directly when it has machine code taking
;; that many arguments, and through the runtime otherwise
(native-corpus-define 'native-funcall '(lambda (f x) (list (funcall f x))))
(native-corpus-define 'native-funcall-tail '(lambda (f x) (funcall f x)))
(equal (list (native-funcall #'native-corpus-car '(4)) (native-funcall #'1+ 1) (native-funcall 'car '(5))
             (native-funcall (lambda (y) (* y 3)) 2) (native-funcall-tail #'native-corpus-car '(6)) (native-funcall-tail #'1+ 6))
       '((4) (2) (5) (6) 6 7))
(equal (mapcar (lambda (f) (handler-case (native-funcall f 1) (error (c) (type-of c))))
               (list 5 'native-corpus-undefined #'cons))
       '(type-error undefined-function program-error))

;; mapcar of one list is a loop that calls a named function directly
(native-corpus-define 'native-mapcar '(lambda (l) (mapcar #'native-corpus-car l)))
(native-corpus-define 'native-mapcar-value '(lambda (f l) (mapcar f l)))
(and (equal (native-mapcar '((1) (2) (3))) '(1 2 3)) (equal (native-mapcar nil) nil)
     (equal (let ((n 10)) (native-mapcar-value (lambda (x) (+ x n)) '(1 2))) '(11 12))
     (eq (handler-case (native-mapcar 5) (type-error () 'not-list)) 'not-list))

;; compositions of car and cdr are chains of the two
(native-corpus-define 'native-cxr '(lambda (x) (list (cadr x) (cddr x) (caddr x) (cdddr x) (caar x) (cadddr x))))
(equal (native-cxr '((1) 2 3 4)) '(2 (3 4) 3 (4) 1 4))
(eql (handler-case (native-cxr '(1 . 2)) (type-error (c) (type-error-datum c))) 2)

;; a form the backend does not handle keeps the function bytecode
(not (native-corpus-define 'native-corpus-bytecode '(lambda (x) (catch 'native-tag x))))
(eql (native-corpus-bytecode 3) 3)
(not (native-corpus-define 'native-corpus-bytecode-landing '(lambda (x) (catch 'native-tag (throw 'native-tag x)))))
(eql (native-corpus-bytecode-landing 3) 3)
