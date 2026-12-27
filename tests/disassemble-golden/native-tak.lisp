(defun native-tak (x y z)
  (if (not (< y x))
      z
      (native-tak (native-tak (1- x) y z)
                  (native-tak (1- y) z x)
                  (native-tak (1- z) x y))))
(let ((ext:*native-code* t))
  (compile 'native-tak))
