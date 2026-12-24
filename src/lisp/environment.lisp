;; The standard functions about the running image and the world outside
;; it: time, the machine, the site, symbols by name, and asking the user.

(in-package "COMMON-LISP")

;;; --- universal time ---

;; Universal time counts seconds from 1900-01-01 00:00 in UTC, seventy
;; years before the Unix epoch. No time zone is known here, so local time
;; is taken as UTC with no daylight saving.
(defconstant %unix-epoch-universal-time 2208988800)

(defun get-universal-time ()
  (+ (%unix-time) %unix-epoch-universal-time))

;; Days from 1970-01-01 to a civil date, and back, as Howard Hinnant's
;; days_from_civil and civil_from_days give them.
(defun %days-from-civil (year month day)
  (let* ((y (if (<= month 2) (- year 1) year))
         (era (floor y 400))
         (yoe (- y (* era 400)))
         (doy (+ (floor (+ (* 153 (+ month (if (> month 2) -3 9))) 2) 5) (- day 1)))
         (doe (+ (* yoe 365) (floor yoe 4) (- (floor yoe 100)) doy)))
    (+ (* era 146097) doe -719468)))

(defun %civil-from-days (days)
  (let* ((z (+ days 719468))
         (era (floor z 146097))
         (doe (- z (* era 146097)))
         (yoe (floor (- doe (floor doe 1460) (- (floor doe 36524)) (floor doe 146096)) 365))
         (y (+ yoe (* era 400)))
         (doy (- doe (- (+ (* 365 yoe) (floor yoe 4)) (floor yoe 100))))
         (mp (floor (+ (* 5 doy) 2) 153))
         (d (+ (- doy (floor (+ (* 153 mp) 2) 5)) 1))
         (m (if (< mp 10) (+ mp 3) (- mp 9))))
    (values (if (<= m 2) (+ y 1) y) m d)))

(defun %check-time-zone (time-zone)
  (unless (and (rationalp time-zone) (<= -24 time-zone 24) (integerp (* time-zone 3600)))
    (error 'type-error :datum time-zone :expected-type '(rational -24 24))))

(defun decode-universal-time (universal-time &optional time-zone)
  (unless (integerp universal-time)
    (error 'type-error :datum universal-time :expected-type 'integer))
  (when time-zone (%check-time-zone time-zone))
  (let ((zone (or time-zone 0)))
    (multiple-value-bind (days seconds)
        (floor (- universal-time (* zone 3600)) 86400)
      (multiple-value-bind (year month date)
          (%civil-from-days (- days 25567))
        (multiple-value-bind (hour rest) (floor seconds 3600)
          (multiple-value-bind (minute second) (floor rest 60)
            (values second minute hour date month year
                    ;; 1900-01-01 was a Monday, which is day 0.
                    (mod days 7)
                    nil
                    zone)))))))

(defun %full-year (year)
  "A year below 100 is the one within fifty years of now that ends in it."
  (if (>= year 100)
      year
      (let* ((now (nth-value 5 (decode-universal-time (get-universal-time))))
             (century (* 100 (floor now 100)))
             (candidate (+ century year)))
        (cond ((> (- candidate now) 50) (- candidate 100))
              ((> (- now candidate) 50) (+ candidate 100))
              (t candidate)))))

(defun encode-universal-time (second minute hour date month year &optional time-zone)
  (when time-zone (%check-time-zone time-zone))
  (let ((days (+ (%days-from-civil (%full-year year) month date) 25567)))
    (+ (* days 86400) (* hour 3600) (* minute 60) second
       (* (or time-zone 0) 3600))))

(defun get-decoded-time ()
  (decode-universal-time (get-universal-time)))

;;; --- the machine and the site ---

(defun lisp-implementation-type () "zisp")
(defun machine-type () (%machine-type))
(defun machine-version () nil)
(defun machine-instance () nil)
(defun software-type () (%software-type))
(defun software-version () nil)
(defun short-site-name () nil)
(defun long-site-name () nil)

;;; --- symbols by name ---

(defun apropos-list (string &optional package)
  "The symbols whose names hold STRING, ignoring case: those accessible
in PACKAGE when it is given, and those in any package otherwise."
  (let ((text (string string))
        (found nil))
    (flet ((consider (symbol)
             (when (search text (symbol-name symbol) :test #'char-equal)
               (pushnew symbol found))))
      (if package
          (do-symbols (symbol package) (consider symbol))
          (do-all-symbols (symbol) (consider symbol))))
    found))

(defun apropos (string &optional package)
  (dolist (symbol (apropos-list string package))
    (fresh-line)
    (prin1 symbol)
    (when (boundp symbol) (write-string " (bound)"))
    (when (fboundp symbol) (write-string " (fbound)")))
  (fresh-line)
  (values))

;;; --- the editor ---

(defun %split-on-spaces (text)
  (let ((words nil) (start nil))
    (dotimes (index (length text))
      (if (char= (char text index) #\Space)
          (when start (push (subseq text start index) words) (setq start nil))
          (unless start (setq start index))))
    (when start (push (subseq text start) words))
    (nreverse words)))

(defun %edit-with (command x)
  (let ((words (and command (%split-on-spaces command)))
        (file (cond ((null x) nil)
                    ((or (stringp x) (pathnamep x)) (namestring (merge-pathnames x)))
                    (t (error "No source file is recorded for ~S." x)))))
    (unless words
      (error "Set VISUAL or EDITOR to the editor ed runs."))
    (multiple-value-bind (code reason)
        (%run-on-terminal (car words) (append (cdr words) (and file (list file))))
      (unless code
        (error "The editor ~A did not start: ~A" (car words) reason)))
    nil))

(defvar *command-line-arguments* nil
  "The arguments that follow the script on zisp's command line, as a list
of strings.")

(defun posix-getenv (name)
  "The value of the environment variable NAME, or NIL when it is unset."
  (%getenv name))

(defstruct (process (:constructor %make-process (exit-code output error))
                    (:copier nil))
  "A program run-program ran: its exit code, and its output and error
output when they were asked for as :stream."
  (exit-code nil :read-only t)
  (output nil :read-only t)
  (error nil :read-only t))

(defun %deliver-process-text (text destination)
  "Send TEXT where DESTINATION says, returning the stream run-program
keeps for :stream."
  (cond ((null destination) nil)
        ((eq destination :stream) (make-string-input-stream text))
        ((eq destination t) (write-string text *standard-output*) nil)
        (t (write-string text destination) nil)))

(defun run-program (program arguments &key search output error directory)
  "Run PROGRAM with the list of strings ARGUMENTS in DIRECTORY, wait for
it, and return a process holding its exit code. OUTPUT and ERROR say
where its standard output and standard error go: NIL discards them, T
writes them to *standard-output*, a stream receives them, and :stream
keeps them as a string input stream. With SEARCH true, a PROGRAM name
with no slash is looked up in PATH."
  (dolist (destination (list output error))
    (unless (or (member destination '(nil t :stream)) (streamp destination))
      (error 'type-error :datum destination :expected-type '(or (member nil t :stream) stream))))
  (let* ((name (namestring program))
         (path (if (or search (find #\/ name)) name (concatenate 'string "./" name))))
    (multiple-value-bind (code output-text error-text)
        (%run-program path arguments (if directory (namestring (merge-pathnames directory)) "."))
      (unless code
        (error "The program ~A did not start: ~A" name error-text))
      (%make-process code
                     (%deliver-process-text output-text output)
                     (%deliver-process-text error-text error)))))

(defun ed (&optional x)
  "Run the editor VISUAL or EDITOR names on the file X designates, or
with no file when X is NIL."
  (%edit-with (and (fboundp '%run-on-terminal)
                   (or (%getenv "VISUAL") (%getenv "EDITOR")))
              x))

;;; --- the heap ---

(defun room (&optional (detail :default))
  "Print the heap figures to *standard-output*: the live bytes and the
collections so far, or every figure when DETAIL is T. Return them as a
property list."
  (unless (member detail '(t nil :default))
    (error 'type-error :datum detail :expected-type '(member t nil :default)))
  (let ((figures (%room)))
    (fresh-line)
    (if (eq detail t)
        (loop for (name figure) on figures by #'cddr
              do (format t "~A: ~:[~D~;~{~D~^ ~}~]~%" name (listp figure) figure))
        (format t "~D live bytes, ~D collections~%"
                (getf figures :live-bytes) (getf figures :collections)))
    figures))

;;; --- characters and integers from text ---

(defun character (character)
  "The character a character designator names: itself, or the one
character of a string or symbol name of length one."
  (cond ((characterp character) character)
        ((and (stringp character) (= (length character) 1)) (char character 0))
        ((and (symbolp character) (= (length (symbol-name character)) 1))
         (char (symbol-name character) 0))
        (t (error 'type-error :datum character :expected-type 'character))))

(defun %whitespace-char-p (char)
  (member char '(#\Space #\Tab #\Newline #\Return #\Page #\Linefeed)))

(defun parse-integer (string &key (start 0) end (radix 10) junk-allowed)
  "The integer STRING spells in RADIX between START and END, with blanks
around it, and the index where reading stopped."
  (let* ((end (or end (length string)))
         (index start)
         (sign 1)
         (value 0)
         (digits 0))
    (loop while (and (< index end) (%whitespace-char-p (char string index)))
          do (incf index))
    (when (and (< index end) (member (char string index) '(#\+ #\-)))
      (when (char= (char string index) #\-) (setq sign -1))
      (incf index))
    (loop while (< index end)
          do (let ((weight (digit-char-p (char string index) radix)))
               (unless weight (return))
               (setq value (+ (* value radix) weight))
               (incf digits)
               (incf index)))
    (cond (junk-allowed
           (values (and (> digits 0) (* sign value)) index))
          (t
           (loop while (and (< index end) (%whitespace-char-p (char string index)))
                 do (incf index))
           (when (or (= digits 0) (< index end))
             (error 'parse-error
                    '%report (list "~S is not an integer in radix ~D: it stops at index ~D."
                                   (subseq string start end) radix index)))
           (values (* sign value) index)))))

;;; --- talking to the user ---

(defun %ask (control arguments)
  (when control
    (fresh-line *query-io*)
    (apply #'format *query-io* control arguments)
    (write-char #\Space *query-io*)
    (force-output *query-io*))
  (string-trim " " (or (read-line *query-io* nil "") "")))

(defun y-or-n-p (&optional control &rest arguments)
  (loop
    (let ((answer (%ask control arguments)))
      (cond ((string-equal answer "y") (return t))
            ((string-equal answer "n") (return nil))
            ((string= answer "") (return nil))
            (t (format *query-io* "~&Please answer y or n. "))))))

(defun yes-or-no-p (&optional control &rest arguments)
  (loop
    (let ((answer (%ask control arguments)))
      (cond ((string-equal answer "yes") (return t))
            ((string-equal answer "no") (return nil))
            ((string= answer "") (return nil))
            (t (format *query-io* "~&Please answer yes or no. "))))))

;;; --- looking at objects ---

(defun %inspect-list-length (list)
  "The length of LIST when it is a proper list, otherwise NIL."
  (do ((count 0 (1+ count))
       (rest list (cdr rest)))
      ((atom rest) (and (null rest) count))))

(defun %inspect-slots (object)
  (mapcar (lambda (slotd)
            (let ((name (slot-definition-name slotd)))
              (if (slot-boundp object name)
                  (list :named (prin1-to-string name) (slot-value object name))
                  (list :unbound (prin1-to-string name)))))
          (class-slots (class-of object))))

(defun %inspect-parts (object)
  "A phrase saying what OBJECT is, and its parts: (:element value),
(:named label value) or (:unbound label), each label a string."
  (let ((length (and (consp object) (%inspect-list-length object))))
    (cond (length
           (values (format nil "is a list of ~D element~:P." length)
                   (mapcar (lambda (element) (list :element element)) object)))
          ((consp object)
           (values "is a cons."
                   (list (list :named "CAR" (car object))
                         (list :named "CDR" (cdr object)))))
          ((and (vectorp object) (not (stringp object)))
           (values (format nil "is a vector of ~D element~:P." (length object))
                   (map 'list (lambda (element) (list :element element)) object)))
          ((hash-table-p object)
           (let ((parts '()))
             (maphash (lambda (key value) (push (list :named (prin1-to-string key) value) parts)) object)
             (values (format nil "is a hash table with ~D entr~:@P." (hash-table-count object))
                     (nreverse parts))))
          ((typep object 'standard-object)
           (values (format nil "is an instance of ~S." (class-name (class-of object)))
                   (%inspect-slots object)))
          ((%structure-p object)
           (values (format nil "is a structure of type ~S." (type-of object))
                   (%inspect-slots object)))
          ((symbolp object)
           (values "is a symbol."
                   (list (list :named "NAME" (symbol-name object))
                         (list :named "PACKAGE" (symbol-package object))
                         (if (boundp object)
                             (list :named "VALUE" (symbol-value object))
                             (list :unbound "VALUE"))
                         (if (fboundp object)
                             (list :named "FUNCTION" (fdefinition object))
                             (list :unbound "FUNCTION"))
                         (list :named "PLIST" (symbol-plist object)))))
          (t
           (values (format nil "is of type ~S." (type-of object)) '())))))

(defun %inspect-show (object stream)
  (multiple-value-bind (description parts) (%inspect-parts object)
    (format stream "~&~S ~A~%" object description)
    (let ((index 0))
      (dolist (part parts)
        (ecase (first part)
          (:element (format stream "  ~D: ~S~%" index (second part)))
          (:named (format stream "  ~D: ~A = ~S~%" index (second part) (third part)))
          (:unbound (format stream "  ~D: ~A is unbound~%" index (second part))))
        (incf index)))))

(defun inspect (object)
  "Show OBJECT's parts numbered and read commands at the `Inspect>` prompt:
a number inspects that part, :up goes back to the previous object and
:quit returns."
  (let ((stream *query-io*)
        (end (list :end))
        (objects (list object)))
    (%inspect-show object stream)
    (loop
      (format stream "Inspect> ")
      (finish-output stream)
      (let ((input (handler-case (read stream nil end)
                     (error () nil))))
        (cond ((or (eq input end) (eq input :quit))
               (fresh-line stream)
               (return (values)))
              ((eq input :up)
               (cond ((cdr objects)
                      (pop objects)
                      (%inspect-show (first objects) stream))
                     (t
                      (format stream "~&;; This is the first object.~%"))))
              ((integerp input)
               (let ((part (nth-value 1 (%inspect-parts (first objects)))))
                 (setf part (and (<= 0 input) (nth input part)))
                 (case (first part)
                   ((nil) (format stream "~&;; There is no part ~D.~%" input))
                   (:unbound (format stream "~&;; ~A is unbound.~%" (second part)))
                   (t (push (car (last part)) objects)
                      (%inspect-show (first objects) stream)))))
              (t
               (format stream "~&;; A number inspects that part, :up goes back to the previous object, and :quit returns.~%")))))))

;; There is no transcript to keep, so dribble only says so.
(defun dribble (&optional pathname)
  (declare (ignore pathname))
  nil)

(defun function-lambda-expression (function)
  "NIL for the lambda expression and the name, which are not kept, and T
for whether FUNCTION may be a closure."
  (unless (functionp function)
    (error 'type-error :datum function :expected-type 'function))
  (values nil t nil))

(defun copy-structure (structure)
  (unless (%structure-p structure)
    (error 'type-error :datum structure :expected-type 'structure-object))
  (%copy-structure structure))

;;; --- modules ---

(defun provide (module-name)
  (pushnew (string module-name) *modules* :test #'string=)
  t)

(defun require (module-name &optional pathname-list)
  (let ((name (string module-name)))
    (unless (member name *modules* :test #'string=)
      (unless pathname-list
        (error "There is no way to load the module ~A." name))
      (dolist (pathname (if (listp pathname-list) pathname-list (list pathname-list)))
        (load pathname))))
  nil)

(in-package "COMMON-LISP-USER")
