;; The standard functions about the running image and the world outside
;; it: time, the machine, the site, symbols by name, and asking the user.

(in-package "COMMON-LISP")

;;; --- universal time ---

;; Universal time counts seconds from 1900-01-01 00:00 in UTC, seventy
;; years before the Unix epoch.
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

(defun %local-offset (universal-time)
  "The seconds east of Greenwich local time is at UNIVERSAL-TIME, daylight
saving included, and whether daylight saving is in effect. A build with
no time zone database, and a time beyond what the system can convert,
take local time as UTC."
  (let ((unix (- universal-time %unix-epoch-universal-time)))
    (if (and (fboundp '%local-time-offset) (typep unix 'fixnum))
        (values-list (%local-time-offset unix))
        (values 0 nil))))

(defun decode-universal-time (universal-time &optional time-zone)
  (unless (integerp universal-time)
    (error 'type-error :datum universal-time :expected-type 'integer))
  (when time-zone (%check-time-zone time-zone))
  (multiple-value-bind (east daylight)
      (if time-zone (values (* time-zone -3600) nil) (%local-offset universal-time))
    (multiple-value-bind (days seconds)
        (floor (+ universal-time east) 86400)
      (multiple-value-bind (year month date)
          (%civil-from-days (- days 25567))
        (multiple-value-bind (hour rest) (floor seconds 3600)
          (multiple-value-bind (minute second) (floor rest 60)
            (values second minute hour date month year
                    ;; 1900-01-01 was a Monday, which is day 0.
                    (mod days 7)
                    daylight
                    (or time-zone (/ (- (if daylight 3600 0) east) 3600)))))))))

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
  (let* ((days (+ (%days-from-civil (%full-year year) month date) 25567))
         (wall (+ (* days 86400) (* hour 3600) (* minute 60) second)))
    (if time-zone
        (+ wall (* time-zone 3600))
        ;; The offset to subtract is the one in effect at the answer, which
        ;; the offset at the wall time read as UTC leads to.
        (- wall (%local-offset (- wall (%local-offset wall)))))))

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

(defstruct (process (:constructor %make-process (pid input output error copies))
                    (:copier nil))
  "A program run-program started: its process id, how it ended, and the
streams that were asked for as :stream."
  (pid nil :read-only t)
  (input nil :read-only t)
  (output nil)
  (error nil)
  (ending :running)
  (code nil)
  (copies nil))

(defun %deliver-process-text (text destination)
  "Send TEXT where DESTINATION says, returning the stream run-program
keeps for :stream."
  (cond ((eq destination :stream) (make-string-input-stream text))
        ((eq destination t) (write-string text *standard-output*) nil)
        ((streamp destination) (write-string text destination) nil)))

(defun %note-ending (process ending &optional code)
  (when ending
    (setf (process-ending process) ending
          (process-code process) code)))

(defun process-status (process)
  "How PROCESS stands: :running, or :exited and its exit code, or
:signaled and the number of the signal that ended it."
  (when (eq (process-ending process) :running)
    (multiple-value-call #'%note-ending process (%process-poll (process-pid process))))
  (if (eq (process-ending process) :running)
      :running
      (values (process-ending process) (process-code process))))

(defun process-alive-p (process)
  "True while PROCESS runs."
  (eq (process-status process) :running))

(defun process-exit-code (process)
  "The exit code of PROCESS, 128 plus the signal number when a signal
ended it, or NIL while it runs."
  (multiple-value-bind (ending code) (process-status process)
    (case ending
      (:exited code)
      (:signaled (+ 128 code)))))

(defun process-wait (process)
  "Wait for PROCESS to end and return its exit code. What is left of its
input is sent to it first, and its output and error output go to the
streams that receive them."
  (let ((copies (process-copies process)))
    (when copies
      (setf (process-copies process) nil)
      (destructuring-bind (input-fd text output-fd output error-fd error) copies
        (multiple-value-bind (output-text error-text) (%process-pump input-fd text output-fd error-fd)
          (when output-fd
            (let ((stream (%deliver-process-text output-text output)))
              (when stream (setf (process-output process) stream))))
          (when error-fd
            (let ((stream (%deliver-process-text error-text error)))
              (when stream (setf (process-error process) stream))))))))
  (when (eq (process-ending process) :running)
    (multiple-value-call #'%note-ending process (%process-reap (process-pid process))))
  (process-exit-code process))

(defun process-kill (process &optional (signal 15))
  "Send PROCESS the signal numbered SIGNAL, 15 to ask it to end unless
another is given. NIL when it has already ended."
  (and (process-alive-p process)
       (%process-kill (process-pid process) signal)))

(defun process-close (process)
  "Close the streams of PROCESS."
  (dolist (stream (list (process-input process) (process-output process) (process-error process)))
    (when stream (close stream)))
  nil)

(defun %stream-text (stream)
  (with-output-to-string (text)
    (loop for c = (read-char stream nil) while c do (write-char c text))))

(defun %redirect-spec (destination)
  "What %process-launch attaches a stream of the program to."
  (cond ((null destination) nil)
        ((or (stringp destination) (pathnamep destination))
         (namestring (merge-pathnames destination)))
        ((eq destination :output) :output)
        (t :pipe)))

(defun run-program (program arguments &key search input output error directory (wait t))
  "Run PROGRAM with the list of strings ARGUMENTS in DIRECTORY and return
a process. With WAIT true, the default, wait for it to end first.

INPUT says what the program reads: NIL reads nothing, a stream or T,
for *standard-input*, is read to its end and sent to it, a file name
names the file it reads, and :stream, with WAIT false, makes a stream
in process-input that writes to it. OUTPUT and ERROR say where its
standard output and standard error go: NIL discards them, T writes them
to *standard-output*, a stream receives them once process-wait runs, a
file name names a file they are added to the end of, and :stream keeps
them in process-output and process-error, for reading as the program
writes them when WAIT is false. ERROR can also be :output, to send
standard error where standard output goes. With SEARCH true, a PROGRAM
name with no slash is looked up in PATH."
  (dolist (destination (list output error))
    (unless (or (member destination '(nil t :stream :output)) (streamp destination)
                (stringp destination) (pathnamep destination))
      (error 'type-error :datum destination
                         :expected-type '(or (member nil t :stream) stream string pathname))))
  (when (eq output :output)
    (error 'type-error :datum output :expected-type '(or (member nil t :stream) stream string pathname)))
  (unless (or (member input '(nil t :stream)) (streamp input) (stringp input) (pathnamep input))
    (error 'type-error :datum input :expected-type '(or (member nil t :stream) stream string pathname)))
  (when (and wait (eq input :stream))
    (error "run-program cannot wait for a program whose input is a stream to write to."))
  (let* ((name (namestring program))
         (path (if (or search (find #\/ name)) name (concatenate 'string "./" name)))
         (text (cond ((eq input t) (%stream-text *standard-input*))
                     ((streamp input) (%stream-text input)))))
    (multiple-value-bind (pid input-fd output-fd error-fd)
        (%process-launch path arguments
                         (if directory (namestring (merge-pathnames directory)) ".")
                         (%redirect-spec input) (%redirect-spec output) (%redirect-spec error))
      (unless pid
        (error "The program ~A did not start: ~A" name input-fd))
      (flet ((piped (destination fd direction)
               (and fd (not wait) (eq destination :stream) (%make-pipe-stream fd direction))))
        (let* ((input-stream (piped input input-fd :output))
               (output-stream (piped output output-fd :input))
               (error-stream (piped error error-fd :input))
               (copies (list (and (not input-stream) input-fd) text
                             (and (not output-stream) output-fd) output
                             (and (not error-stream) error-fd) error))
               (process (%make-process pid input-stream output-stream error-stream
                                       (and (or (first copies) (third copies) (fifth copies))
                                            copies))))
          (when wait (process-wait process))
          process)))))

(defun open-tcp-stream (host port)
  "A stream of octets over a TCP connection to PORT on HOST, a host name
or an address, for reading and writing. Closing the stream closes the
connection."
  (unless (fboundp '%tcp-connect)
    (error "This build of zisp cannot open a network connection."))
  (multiple-value-bind (stream reason) (%tcp-connect host port)
    (unless stream
      (error "The connection to ~A on port ~D failed: ~A." host port reason))
    stream))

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

(defun %provide-built-in (module-name)
  "Load the library built into zisp that MODULE-NAME names, returning
true, or return NIL when there is none."
  (let ((stream (%contrib-stream (string module-name))))
    (when stream
      (load stream)
      t)))

(defvar *module-provider-functions* (list '%provide-built-in)
  "Functions require calls in turn with a module name it is given no
pathnames for, until one returns true, having loaded the module.")

(defun require (module-name &optional pathname-list)
  (let ((name (string module-name)))
    (unless (member name *modules* :test #'string=)
      (cond (pathname-list
             (dolist (pathname (if (listp pathname-list) pathname-list (list pathname-list)))
               (load pathname)))
            ((not (some (lambda (provider) (funcall provider module-name))
                        *module-provider-functions*))
             (error "There is no way to load the module ~A." name)))))
  nil)

(in-package "COMMON-LISP-USER")
