;;;; Run benchmarks from vendor/cl-bench and write one line per benchmark to
;;;; cl-user::*bench-results-file*: "NAME SECONDS", the median CPU time of
;;;; cl-user::*bench-repeats* runs after a warm-up run, or "NAME error
;;;; CONDITION-TYPE" when the benchmark signals an error.
;;;;
;;;; tests/run-bench.sh sets these before loading this file:
;;;;   cl-user::*bench-root*         the cl-bench directory, ending in /
;;;;   cl-user::*bench-fasl-dir*     a directory for fasls, ending in /, or
;;;;                                 NIL to load the sources
;;;;   cl-user::*bench-results-file*
;;;;   cl-user::*bench-repeats*
;;;;   cl-user::*bench-only*         a list of names to run, or NIL for all

(in-package :cl-user)

#+clisp (setq custom:*warn-on-floating-point-contagion* nil)
#+sbcl (setf (sb-ext:bytes-consed-between-gcs) 25000000)

(defpackage :cl-bench
  (:use :common-lisp)
  (:export #:*misc-dir*))

(defparameter cl-bench:*misc-dir* (merge-pathnames "misc/" *bench-root*))

(defparameter *bench-files*
  '("gabriel" "richards" "crc40" "bignum" "ratios" "hash" "arrays" "clos" "deflate"))

(dolist (name *bench-files*)
  (let ((source (merge-pathnames (format nil "files/~A.lisp" name) *bench-root*)))
    (if *bench-fasl-dir*
        (load (compile-file source :output-file
                            (merge-pathnames (make-pathname :name name :type nil)
                                             *bench-fasl-dir*)))
        (load source))))

;;; Name, function, and the number of calls one run makes, as
;;; vendor/cl-bench/tests.lisp gives them.
(defparameter *benchmarks*
  '(("boyer" "CL-BENCH.GABRIEL" "BOYER" 30)
    ("browse" "CL-BENCH.GABRIEL" "BROWSE" 10)
    ("ctak" "CL-BENCH.GABRIEL" "RUN-CTAK" 300)
    ("dderiv" "CL-BENCH.GABRIEL" "DDERIV-RUN" 50)
    ("deriv" "CL-BENCH.GABRIEL" "DERIV-RUN" 60)
    ("destructive" "CL-BENCH.GABRIEL" "RUN-DESTRUCTIVE" 100)
    ("div2-test-1" "CL-BENCH.GABRIEL" "RUN-DIV2-TEST1" 200)
    ("div2-test-2" "CL-BENCH.GABRIEL" "RUN-DIV2-TEST2" 200)
    ("fft" "CL-BENCH.GABRIEL" "RUN-FFT" 30)
    ("frpoly/fixnum" "CL-BENCH.GABRIEL" "RUN-FRPOLY/FIXNUM" 100)
    ("frpoly/bignum" "CL-BENCH.GABRIEL" "RUN-FRPOLY/BIGNUM" 30)
    ("frpoly/float" "CL-BENCH.GABRIEL" "RUN-FRPOLY/FLOAT" 100)
    ("puzzle" "CL-BENCH.GABRIEL" "RUN-PUZZLE" 150)
    ("tak" "CL-BENCH.GABRIEL" "RUN-TAK" 300)
    ("takl" "CL-BENCH.GABRIEL" "RUN-TAKL" 100)
    ("stak" "CL-BENCH.GABRIEL" "RUN-STAK" 200)
    ("traverse" "CL-BENCH.GABRIEL" "RUN-TRAVERSE" 10)
    ("triangle" "CL-BENCH.GABRIEL" "RUN-TRIANGLE" 5)
    ("richards" "CL-BENCH.RICHARDS" "RICHARDS" 5)
    ("crc40" "CL-BENCH.CRC" "RUN-CRC40" 2)
    ("bignum/elem-100-1000" "CL-BENCH.BIGNUM" "RUN-ELEM-100-1000" 10)
    ("bignum/elem-1000-100" "CL-BENCH.BIGNUM" "RUN-ELEM-1000-100" 10)
    ("bignum/elem-10000-1" "CL-BENCH.BIGNUM" "RUN-ELEM-10000-1" 10)
    ("bignum/pari-100-10" "CL-BENCH.BIGNUM" "RUN-PARI-100-10" 10)
    ("bignum/pari-200-5" "CL-BENCH.BIGNUM" "RUN-PARI-200-5" 10)
    ("bignum/pari-1000-1" "CL-BENCH.BIGNUM" "RUN-PARI-1000-1" 1)
    ("pi-decimal/small" "CL-BENCH.BIGNUM" "RUN-PI-DECIMAL/SMALL" 100)
    ("pi-decimal/big" "CL-BENCH.BIGNUM" "RUN-PI-DECIMAL/BIG" 2)
    ("pi-atan" "CL-BENCH.BIGNUM" "RUN-PI-ATAN" 200)
    ("pi-ratios" "CL-BENCH.RATIOS" "RUN-PI-RATIOS" 2)
    ("hash-strings" "CL-BENCH.HASH" "HASH-STRINGS" 2)
    ("hash-integers" "CL-BENCH.HASH" "HASH-INTEGERS" 10)
    ("1d-arrays" "CL-BENCH.ARRAYS" "BENCH-1D-ARRAYS" 4)
    ("2d-arrays" "CL-BENCH.ARRAYS" "BENCH-2D-ARRAYS" 2)
    ("3d-arrays" "CL-BENCH.ARRAYS" "BENCH-3D-ARRAYS" 1)
    ("bitvectors" "CL-BENCH.ARRAYS" "BENCH-BITVECTORS" 3)
    ("bench-strings" "CL-BENCH.ARRAYS" "BENCH-STRINGS" 3)
    ("fill-strings/adjust" "CL-BENCH.ARRAYS" "BENCH-STRINGS/ADJUSTABLE" 1)
    ("string-concat" "CL-BENCH.ARRAYS" "BENCH-STRING-CONCAT" 1)
    ("search-sequence" "CL-BENCH.ARRAYS" "BENCH-SEARCH-SEQUENCE" 2)
    ("clos-defclass" "CL-BENCH.CLOS" "RUN-DEFCLASS" 2)
    ("clos-defmethod" "CL-BENCH.CLOS" "RUN-DEFMETHOD" 10)
    ("clos-instantiate" "CL-BENCH.CLOS" "MAKE-INSTANCES" 4)
    ("clos-instantiate/simple" "CL-BENCH.CLOS" "MAKE-INSTANCES/SIMPLE" 100)
    ("methodcalls" "CL-BENCH.CLOS" "METHODCALLS/SIMPLE" 5)
    ("methodcalls+after" "CL-BENCH.CLOS" "METHODCALLS/SIMPLE+AFTER" 5)
    ("methodcalls/complex" "CL-BENCH.CLOS" "METHODCALLS/COMPLEX" 5)
    ("eql-specialized-fib" "CL-BENCH.CLOS" "RUN-EQL-FIB" 5)
    ("deflate-file" "CL-BENCH.DEFLATE" "RUN-DEFLATE-FILE" 100)))


(defun bench-gc ()
  #+sbcl (sb-ext:gc :full t)
  #+clisp (ext:gc)
  #+zisp (ext:gc))

(defun bench-seconds (benchmark calls)
  (bench-gc)
  (let ((start (get-internal-run-time)))
    (dotimes (call calls)
      (funcall benchmark))
    (/ (- (get-internal-run-time) start)
       (float internal-time-units-per-second 1d0))))

(defun median (numbers)
  (let ((sorted (sort (copy-list numbers) #'<)))
    (nth (floor (length sorted) 2) sorted)))

(defun bench-digest (object)
  "A number from OBJECT's contents that is the same in every implementation."
  (let ((digest 0))
    (labels ((mix (amount)
               (setf digest (mod (+ (* digest 31) amount) 1000000007)))
             (walk (item)
               (typecase item
                 (null (mix 1))
                 (cons (mix 2)
                  (loop for tail = item then (cdr tail)
                        while (consp tail)
                        do (walk (car tail))
                        finally (walk tail)))
                 (integer (mix (mod item 1000000007)))
                 (ratio (walk (numerator item)) (walk (denominator item)))
                 (float (mix (mod (round item) 1000000007)))
                 (character (mix (char-code item)))
                 (symbol (walk (symbol-name item)))
                 (string (mix 3) (loop for code across item do (mix (char-code code))))
                 (vector (mix 4) (loop for element across item do (walk element)))
                 (t (mix 5)))))
      (walk object)
      digest)))

;;; Each check takes the value the benchmark's last warm-up call returned
;;; and computes the value the benchmark's work leads to. Most cl-bench
;;; functions discard what they compute, so a check reads the state the run
;;; leaves behind, or calls the functions the benchmark calls.
(defvar *checks* (make-hash-table :test #'equal))

(defmacro defcheck (name expected (result) &body body)
  `(setf (gethash ,name *checks*)
         (cons ',expected (lambda (,result) (declare (ignorable ,result)) ,@body))))

(define-condition benchmark-mismatch (error)
  ((expected :initarg :expected :reader mismatch-expected)
   (actual :initarg :actual :reader mismatch-actual))
  (:report (lambda (condition stream)
             (format stream "expected ~S, got ~S"
                     (mismatch-expected condition) (mismatch-actual condition)))))

(in-package :cl-bench.gabriel)

(cl-user::defcheck "boyer" (nil 440114239) (result)
  (list result
        (cl-user::bench-digest
         (rewrite (apply-subst '((x f (plus (plus a b) (plus c (zero))))
                                 (y f (times (times a b) (plus c d)))
                                 (z f (reverse (append (append a b) (nil))))
                                 (u equal (plus a b) (difference x y))
                                 (w lessp (remainder a b) (member a (length b))))
                               '(implies (and (implies x y)
                                              (and (implies y z)
                                                   (and (implies z u) (implies u w))))
                                         (implies x w)))))))

(cl-user::defcheck "browse" 400 (result)
  (let ((browse-rand 21)
        (matches 0))
    (dolist (unit (randomize (init-browse 100 10 4 '((a a a b b b b a a a a a b b a a a)
                                                     (a a b b b b a a (a a) (b b))
                                                     (a a a b (b a) b a b a)))))
      (dolist (pattern '((*a ?b *b ?b a *a a *b *a)
                         (*a *b *b *a (*a) (*b))
                         (? ? * (b a) * ? ?)))
        (dolist (data (get unit 'pattern))
          (when (match pattern data ())
            (incf matches)))))
    matches))

(cl-user::defcheck "ctak" 9 (result) result)

(cl-user::defcheck "dderiv" 837038020 (result)
  (cl-user::bench-digest (dderiv '(+ (* 3 x x) (* a x x) (* b x) 5))))

(cl-user::defcheck "deriv" 837038020 (result)
  (cl-user::bench-digest (deriv '(+ (* 3 x x) (* a x x) (* b x) 5))))

(cl-user::defcheck "destructive" 596756883 (result)
  (flet ((destructive-lists (n m)
           (let ((l (do ((i 10 (1- i))
                         (a () (push () a)))
                        ((= i 0) a))))
             (do ((i n (1- i)))
                 ((= i 0))
               (cond ((null (car l))
                      (do ((l l (cdr l)))
                          ((null l))
                        (or (car l)
                            (rplaca l (cons () ())))
                        (nconc (car l)
                               (do ((j m (1- j))
                                    (a () (push () a)))
                                   ((= j 0) a)))))
                     (t
                      (do ((l1 l (cdr l1))
                           (l2 (cdr l) (cdr l2)))
                          ((null l2))
                        (rplacd (do ((j (floor (length (car l2)) 2) (1- j))
                                     (a (car l2) (cdr a)))
                                    ((zerop j) a)
                                  (rplaca a i))
                                (let ((n (floor (length (car l1)) 2)))
                                  (cond ((= n 0) (rplaca l1 ())
                                         (car l1))
                                        (t
                                         (do ((j n (1- j))
                                              (a (car l1) (cdr a)))
                                             ((= j 1)
                                              (prog1 (cdr a)
                                                (rplacd a ())))
                                           (rplaca a i))))))))))
             l)))
    (cl-user::bench-digest (destructive-lists 600 50))))

(cl-user::defcheck "div2-test-1" 100 (result)
  (length (iterative-div2 div2-l)))

(cl-user::defcheck "div2-test-2" 100 (result)
  (length (recursive-div2 div2-l)))

(cl-user::defcheck "fft" ((0 1536 0) (256 -1024 0) (512 -512 0)) (result)
  (let ((real-part (make-array 1025 :element-type 'single-float :initial-element 0.0))
        (imaginary-part (make-array 1025 :element-type 'single-float :initial-element 0.0)))
    (dotimes (index 1024)
      (setf (aref real-part (1+ index)) (float (mod index 4))))
    (fft real-part imaginary-part)
    (loop for index from 1 to 1024
          when (> (+ (abs (aref real-part index)) (abs (aref imaginary-part index))) 1.0)
            collect (list (1- index) (round (aref real-part index)) (round (aref imaginary-part index))))))

(cl-user::defcheck "frpoly/fixnum" 535674457 (result)
  (cl-user::bench-digest (pexptsq *frpoly-r* 15)))

(cl-user::defcheck "frpoly/bignum" 140412285 (result)
  (cl-user::bench-digest (pexptsq *frpoly-r2* 15)))

(cl-user::defcheck "frpoly/float" 535674457 (result)
  (cl-user::bench-digest (pexptsq *frpoly-r3* 15)))

(cl-user::defcheck "puzzle" t (result) result)

(cl-user::defcheck "tak" 7 (result) result)

(cl-user::defcheck "takl" (7 6 5 4 3 2 1) (result) result)

(cl-user::defcheck "stak" 7 (result) result)

(cl-user::defcheck "traverse" 100 (result)
  (traverse *root*))

(cl-user::defcheck "triangle" (775 (13)) (result)
  (let ((answer ())
        (final ()))
    (try 22 1)
    (list (length answer) (sort (copy-list final) #'<))))

(in-package :cl-bench.richards)

(cl-user::defcheck "richards" (23246 9297) (result)
  (list queuePacketCount holdCount))

(in-package :cl-bench.crc)

(cl-user::defcheck "crc40" 549793628164 (result) result)

(in-package :cl-bench.bignum)

(cl-user::defcheck "bignum/elem-100-1000" (4 370087167) (result)
  (list (cl-user::bench-digest *y*) (cl-user::bench-digest *z*)))

(cl-user::defcheck "bignum/elem-1000-100" (1 991750955) (result)
  (list (cl-user::bench-digest *y*) (cl-user::bench-digest *z*)))

(cl-user::defcheck "bignum/elem-10000-1" (1 621177518) (result)
  (list (cl-user::bench-digest *y*) (cl-user::bench-digest *z*)))

(cl-user::defcheck "bignum/pari-100-10" (283525553 683698296) (result)
  (list (cl-user::bench-digest *y*) (cl-user::bench-digest *z*)))

(cl-user::defcheck "bignum/pari-200-5" (971563457 955874509) (result)
  (list (cl-user::bench-digest *y*) (cl-user::bench-digest *z*)))

(cl-user::defcheck "bignum/pari-1000-1" (953986680 209384018) (result)
  (list (cl-user::bench-digest *y*) (cl-user::bench-digest *z*)))

(cl-user::defcheck "pi-decimal/small" 266238169 (result)
  (cl-user::bench-digest (compute-pi-decimal 200)))

(cl-user::defcheck "pi-decimal/big" 900884747 (result)
  (cl-user::bench-digest (compute-pi-decimal 1000)))

(cl-user::defcheck "pi-atan" 88474159 (result)
  (cl-user::bench-digest (calc-pi-atan 1000)))

(in-package :cl-bench.ratios)

(cl-user::defcheck "pi-ratios" 3141592653589793238462643383279502884197169399375105820974944592307816406286209 (result)
  (find-pi 20 1000 78))

(in-package :cl-bench.hash)

(defun table-totals ()
  (let ((sum 0))
    (maphash (lambda (key value)
               (declare (ignore key))
               (incf sum value))
             *table*)
    (list (hash-table-count *table*) sum)))

(cl-user::defcheck "hash-strings" ((100000 9999900000) 510) (result)
  (list (table-totals) (gethash "FF" *table*)))

(cl-user::defcheck "hash-integers" ((100000 10000100000) 200000) (result)
  (list (table-totals) (gethash 99999 *table*)))

;;; The array benchmarks keep their arrays in local variables, so these
;;; checks repeat each benchmark's operations on smaller arrays.
(in-package :cl-bench.arrays)

(cl-user::defcheck "1d-arrays" (nil 0 18) (result)
  (let ((ones (make-array 6 :element-type '(integer 0 1000) :initial-element 1))
        (twos (make-array 6 :element-type '(integer 0 1000) :initial-element 2))
        (threes (make-array 6 :element-type '(integer 0 2000))))
    (dotimes (pos 6)
      (setf (aref threes pos) (+ (aref ones pos) (aref twos pos))))
    (list (search (list 4 5 6) threes) (search (list 3 3) threes) (reduce #'+ threes))))

(cl-user::defcheck "2d-arrays" (3 36) (result)
  (let ((ones (make-array '(3 4) :element-type '(integer 0 1000) :initial-element 1))
        (twos (make-array '(3 4) :element-type '(integer 0 1000) :initial-element 2))
        (threes (make-array '(3 4) :element-type '(integer 0 2000)))
        (sum 0))
    (dotimes (i 3)
      (dotimes (j 4)
        (setf (aref threes i j) (+ (aref ones i j) (aref twos i j)))))
    (dotimes (i 3)
      (dotimes (j 4)
        (incf sum (aref threes i j))))
    (list (aref threes 2 3) sum)))

(cl-user::defcheck "3d-arrays" (3 72) (result)
  (let ((ones (make-array '(2 3 4) :element-type '(integer 0 1000) :initial-element 1))
        (twos (make-array '(2 3 4) :element-type '(integer 0 1000) :initial-element 2))
        (threes (make-array '(2 3 4) :element-type '(integer 0 2000)))
        (sum 0))
    (dotimes (i 2)
      (dotimes (j 3)
        (dotimes (k 4)
          (setf (aref threes i j k) (+ (aref ones i j k) (aref twos i j k))))))
    (dotimes (i 2)
      (dotimes (j 3)
        (dotimes (k 4)
          (incf sum (aref threes i j k)))))
    (list (aref threes 1 2 3) sum)))

(cl-user::defcheck "bitvectors" (#*01100110 #*11101110 #*00100100) (result)
  (let ((left (copy-seq #*00110101))
        (right (copy-seq #*01010011))
        (target (make-array 8 :element-type 'bit)))
    (list (copy-seq (bit-xor left right target))
          (copy-seq (bit-nand left right target))
          (bit-and left target))))

(cl-user::defcheck "bench-strings" (0 "XXZZZXXX") (result)
  (let ((zzz (make-string 8 :initial-element #\z))
        (xxx (make-string 8)))
    (fill xxx #\x)
    (replace xxx zzz :start1 2 :end2 3)
    (list (search "xxz" xxx) (nstring-upcase xxx))))

(cl-user::defcheck "fill-strings/adjust" (300 1 26269275) (result)
  (let ((sink (make-array 10 :element-type 'character :adjustable t :fill-pointer 0)))
    (dotimes (i 300)
      (vector-push-extend (code-char (mod i 128)) sink))
    (list (length sink) (char-code (char sink 129)) (cl-user::bench-digest sink))))

(cl-user::defcheck "string-concat" 9000 (result)
  (length (with-output-to-string (output)
            (dotimes (i 1000)
              (write-sequence "hi there!" output)))))

(cl-user::defcheck "search-sequence" (nil 20 2020 2000) (result)
  (let ((haystack (make-array 3000 :element-type '(integer 0 1000))))
    (dotimes (i 3000)
      (setf (aref haystack i) (mod i 1000)))
    (list (find -1 haystack :test #'=)
          (position 20 haystack :test #'=)
          (position 20 haystack :test #'= :from-end t)
          (search #(0 1 2 3 4) haystack :from-end t))))

(in-package :cl-bench.clos)

(cl-user::defcheck "clos-defclass" 31 (result)
  (funcall (make-accessor-name 10 3) (make-instance (make-class-name 10 3))))

(cl-user::defcheck "clos-defmethod" 1552356847641600 (result)
  (simple-method (make-instance (make-class-name 10 4)) 2))

(cl-user::defcheck "clos-instantiate" (43 43) (result)
  (list (funcall (make-accessor-name 10 0) (aref *instances* 0))
        (funcall (make-accessor-name 10 4) (aref *instances* 4))))

(cl-user::defcheck "clos-instantiate/simple" ("The first attribute" 42) (result)
  (let ((instance (make-instance 'a-derived-class :attribute-one "The first attribute")))
    (list (attribute-one instance) (attribute-two instance))))

(cl-user::defcheck "methodcalls" 1628081571916800 (result)
  (simple-method (aref *instances* 4) 2))

(cl-user::defcheck "methodcalls+after" (40 160) (result)
  (list (funcall (make-accessor-name 10 2) (aref *instances* 2))
        (funcall (make-accessor-name 10 4) (aref *instances* 4))))

(cl-user::defcheck "methodcalls/complex" 7 (result)
  (complex-method (aref *instances* 4) 7))

(cl-user::defcheck "eql-specialized-fib" 1346269 (result) result)

(in-package :cl-bench.deflate)

(cl-user::defcheck "deflate-file" (12965 t 491202229) (result)
  (let* ((octets (with-open-file (in (merge-pathnames "message.gz" cl-bench:*misc-dir*)
                                     :element-type '(unsigned-byte 8))
                   (let ((buffer (make-array (file-length in) :element-type '(unsigned-byte 8))))
                     (read-sequence buffer in)
                     buffer)))
         (flags (aref octets 3))
         (start 10))
    (when (logtest flags 4)
      (incf start (+ 2 (aref octets 10) (* 256 (aref octets 11)))))
    (when (logtest flags 8)
      (setf start (1+ (position 0 octets :start start))))
    (when (logtest flags 16)
      (setf start (1+ (position 0 octets :start start))))
    (when (logtest flags 2)
      (incf start 2))
    (let* ((output (rfc1951-uncompress-octets octets :start start))
           (end (length octets))
           (size (+ (aref octets (- end 4))
                    (ash (aref octets (- end 3)) 8)
                    (ash (aref octets (- end 2)) 16)
                    (ash (aref octets (- end 1)) 24))))
      (list (length output) (= size (length output)) (cl-user::bench-digest output)))))

(in-package :cl-user)

(defun warm-up-and-check (name benchmark calls)
  "Run BENCHMARK CALLS times untimed, then compare the benchmark's check with
its known value."
  (let ((result nil)
        (check (or (gethash name *checks*) (error "~A has no check" name))))
    (bench-gc)
    (dotimes (call calls)
      (setf result (funcall benchmark)))
    (let ((actual (funcall (cdr check) result)))
      (unless (equal actual (car check))
        (error 'benchmark-mismatch :expected (car check) :actual actual)))))

(with-open-file (out *bench-results-file* :direction :output :if-exists :supersede)
  (dolist (entry *benchmarks*)
    (destructuring-bind (name package symbol calls) entry
      (when (or (null *bench-only*) (member name *bench-only* :test #'string=))
        (handler-case
            (let ((benchmark (symbol-function (find-symbol symbol package))))
              (warm-up-and-check name benchmark calls)
              (let ((times (loop repeat *bench-repeats*
                                 collect (bench-seconds benchmark calls))))
                (format out "~A ~,3F~%" name (median times))
                (format t "~A~%" name)))
          (error (condition)
            (format out "~A error ~S~%" name (type-of condition))
            (format t "~A error: ~A~%" name condition)))
        (finish-output out)
        (finish-output)))))
