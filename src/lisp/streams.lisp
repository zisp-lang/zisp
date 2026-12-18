;;;; Reading and writing whole sequences.

(in-package "COMMON-LISP")

(defun %character-stream-p (stream)
  (let ((type (stream-element-type stream)))
    (or (eq type 'character) (eq type 'base-char) (subtypep type 'character))))

(defun %check-sequence-bounds (start end)
  (unless (and (integerp start) (>= start 0))
    (error 'type-error :datum start :expected-type 'unsigned-byte))
  (unless (or (null end) (and (integerp end) (>= end 0)))
    (error 'type-error :datum end :expected-type '(or null unsigned-byte))))

(defun read-sequence (sequence stream &key (start 0) end)
  (%check-sequence-bounds start end)
  (let ((end (or end (length sequence)))
        (characters (%character-stream-p stream)))
    (do ((index start (1+ index)))
        ((>= index end) index)
      (let ((item (if characters (read-char stream nil :eof) (read-byte stream nil :eof))))
        (when (eq item :eof) (return index))
        (setf (elt sequence index) item)))))

(defun write-sequence (sequence stream &key (start 0) end)
  (%check-sequence-bounds start end)
  (let ((characters (%character-stream-p stream)))
    (if (and characters (stringp sequence))
        (write-string sequence stream :start start :end end)
        (let ((items (subseq sequence start end)))
          (if characters
              (map nil (lambda (c) (write-char c stream)) items)
              (map nil (lambda (b) (write-byte b stream)) items))))
    sequence))

(export '(read-sequence write-sequence))

(in-package "COMMON-LISP-USER")
