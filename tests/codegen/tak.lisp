;; TAK compiled to bytecode and to native code, timed the way
;; `tests/codegen/tak.c` times its C renderings, so they can be put side
;; by side.

(defun codegen-tak (x y z)
  (if (not (< y x))
      z
      (codegen-tak (codegen-tak (1- x) y z)
                   (codegen-tak (1- y) z x)
                   (codegen-tak (1- z) x y))))

(defun codegen-tak-native (x y z)
  (if (not (< y x))
      z
      (codegen-tak-native (codegen-tak-native (1- x) y z)
                          (codegen-tak-native (1- y) z x)
                          (codegen-tak-native (1- z) x y))))

(let ((ext:*native-code* nil))
  (compile 'codegen-tak))
(compile 'codegen-tak-native)

(defun codegen-tak-time (label tak)
  (let ((start (get-internal-run-time)))
    (let ((result (funcall tak 24 16 8)))
      (format t "~a ~d ~,1f ms~%" label result
              (/ (* 1000.0 (- (get-internal-run-time) start)) internal-time-units-per-second)))))

(codegen-tak-time "TAK-BYTECODE" #'codegen-tak)
(codegen-tak-time "TAK-NATIVE" #'codegen-tak-native)
