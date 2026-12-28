;; A form that allocates for a long time gets its collections while it
;; runs rather than waiting for the next top-level form: the nursery is
;; reclaimed in place once it has been handed out, so the loop below
;; keeps reusing the same nursery instead of spilling into the tenured
;; space.
;;
;; Every check must hold, and the count at the end says how many ran.

(defvar *checks* 0)

(defmacro check (form)
  `(if ,form
       (setq *checks* (1+ *checks*))
       (error "gc check failed: ~s" ',form)))

(defvar *capacity* (getf (room) :nursery-capacity))
(defvar *peak* 0)
(defvar *collections-before* 0)
(defvar *collections-during* 0)

(let ((before (getf (room) :collections)))
  (loop for i below (* 2 (floor *capacity* 16))
        do (cons nil nil)
           (when (zerop (mod i 1000))
             (let ((used (getf (room) :nursery-bytes)))
               (when (> used *peak*) (setq *peak* used)))))
  (setq *collections-before* before)
  (setq *collections-during* (- (getf (room) :collections) before)))

(check (> *collections-during* 0))
;; The young conses and the other young objects each have a region of
;; the nursery's capacity.
(check (<= *peak* (* 2 *capacity*)))

;; Every collection was timed and counted. Both figures come from one
;; reading, since asking for a second one allocates and a build that
;; collects on a counter would collect again between the two.
(defvar *snapshot* (room))

(check (= (apply #'+ (getf *snapshot* :gc-pauses)) (getf *snapshot* :collections)))

;; The clock those timings come from counts in the units it advertises
;; and only ever moves forward.
(defvar *clock-reading* (get-internal-real-time))

(check (= internal-time-units-per-second 1000000))
(check (integerp *clock-reading*))
(check (>= (get-internal-real-time) *clock-reading*))
