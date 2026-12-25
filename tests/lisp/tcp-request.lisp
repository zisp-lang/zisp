;;;; Send an HTTP request for /stock to the server on 127.0.0.1 at the
;;;; port ZISP_TCP_PORT names, and print the element type of the stream,
;;;; the response, and what close returns.

(let* ((port (parse-integer (ext:posix-getenv "ZISP_TCP_PORT")))
       (stream (ext:open-tcp-stream "127.0.0.1" port))
       (request (format nil "GET /stock HTTP/1.0~C~C~C~C" #\Return #\Newline #\Return #\Newline))
       (head (make-array 4 :element-type '(unsigned-byte 8))))
  (write-sequence (map 'vector #'char-code request) stream)
  (finish-output stream)
  (read-sequence head stream)
  (let ((rest (loop for byte = (read-byte stream nil) while byte collect byte)))
    (format t "~S~%~A~A~%~S~%"
            (stream-element-type stream)
            (map 'string #'code-char head)
            (remove #\Return (map 'string #'code-char rest))
            (close stream))))
