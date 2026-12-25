;;;; Install Quicklisp from the server ZISP_QUICKLISP_SERVER names into
;;;; the directory ZISP_QUICKLISP_HOME names, then load alexandria with it.

(load "vendor/quicklisp-bootstrap/quicklisp.lisp")

(defvar *server* (ext:posix-getenv "ZISP_QUICKLISP_SERVER"))

(quicklisp-quickstart:install
 :path (ext:posix-getenv "ZISP_QUICKLISP_HOME")
 :client-url (format nil "~A/client/quicklisp.sexp" *server*)
 :dist-url (format nil "~A/dist/quicklisp.txt" *server*))

(ql:quickload "alexandria")

(format t "~&~S~%" (alexandria:flatten '((1 2) (3))))
