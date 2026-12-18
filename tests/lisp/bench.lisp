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

(defun bench-seconds (function calls)
  (bench-gc)
  (let ((start (get-internal-run-time)))
    (dotimes (call calls)
      (funcall function))
    (/ (- (get-internal-run-time) start)
       (float internal-time-units-per-second 1d0))))

(defun median (numbers)
  (let ((sorted (sort (copy-list numbers) #'<)))
    (nth (floor (length sorted) 2) sorted)))

(with-open-file (out *bench-results-file* :direction :output :if-exists :supersede)
  (dolist (entry *benchmarks*)
    (destructuring-bind (name package symbol calls) entry
      (when (or (null *bench-only*) (member name *bench-only* :test #'string=))
        (handler-case
            (let ((function (symbol-function (find-symbol symbol package))))
              (bench-seconds function calls)
              (let ((times (loop repeat *bench-repeats*
                                 collect (bench-seconds function calls))))
                (format out "~A ~,3F~%" name (median times))
                (format t "~A~%" name)))
          (error (condition)
            (format out "~A error ~S~%" name (type-of condition))
            (format t "~A error: ~A~%" name condition)))
        (finish-output out)
        (finish-output)))))
