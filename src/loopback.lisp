(in-package #:js-bridge-protocol)

;;; A JavaScript side in plain Lisp, for tests and development, and the reference
;;; for a real one: it sees and answers the same texts.

(defclass loopback-bridge (js-bridge)
  ((octets-p :initarg :octets :initform t :reader bridge-octets-p)
   (functions :initform (make-hash-table :test 'equal) :reader loopback-functions
              :documentation "Name -> (function . async-p).")
   (calls :initform '() :accessor loopback-recorded
          :documentation "(name . args), newest first.")
   (queue :initform '() :accessor loopback-queue
          :documentation "(id message-text parcel), oldest first.")
   (open-ids :initform (make-hash-table :test 'equal) :reader loopback-open-ids
             :documentation "The ids of the calls that may still emit.")
   (last-parcel :initform 0 :accessor loopback-last-parcel)
   (parcels :initform (make-hash-table) :reader loopback-parcels
            :documentation "Parcel -> the octet vectors Lisp has not taken yet."))
  (:documentation "A bridge whose JavaScript functions are Lisp functions."))

(defun make-loopback-bridge (&key (octets t))
  "A LOOPBACK-BRIDGE with no functions but the built-in ones. With OCTETS NIL it does not
move octet vectors itself, so they travel as base64: for testing that way."
  (make-instance 'loopback-bridge :octets octets))

(defmethod bridge-name ((bridge loopback-bridge))
  "loopback")

(defun loopback-register (bridge name function &key async)
  "Make FUNCTION the JavaScript function NAME of BRIDGE. Return NAME.

FUNCTION takes the decoded args and returns the value; an error it signals is
the failure. With ASYNC it takes the args and a function EMIT, to be called now
or later, (funcall emit value &key octets more error): that queues one result for
LOOPBACK-PUMP. MORE keeps the call open; ERROR, a message string, fails it.

A call that brings octets gives FUNCTION one more argument, the list of the
vectors. A list of octet vectors as FUNCTION's second value, or as EMIT's OCTETS,
goes to Lisp with the value. All of them are copies."
  (check-type name string)
  (setf (gethash name (loopback-functions bridge)) (cons function (and async t)))
  name)

(defun loopback-calls (bridge)
  "The calls BRIDGE got, a fresh list of (name . args), oldest first."
  (reverse (loopback-recorded bridge)))

(defun copy-octets (octets)
  (mapcar (lambda (vector) (copy-seq (octet-vector vector))) octets))

(defun encode-with-octets (bridge object octets)
  "The text of OBJECT, an answer or a result that brings OCTETS, and the parcel they are
in, or NIL."
  (let ((octets (copy-octets octets))
        (parcel nil))
    (when octets
      (setf (gethash "octets" object)
            (cond ((bridge-octets-p bridge)
                   (setf parcel (incf (loopback-last-parcel bridge)))
                   (object "parcel" parcel "lengths" (map 'vector #'length octets)))
                  (t (base64-texts octets)))))
    ;; Encoded first: a value JSON cannot carry leaves no parcel.
    (let ((text (encode object)))
      (when parcel
        (setf (gethash parcel (loopback-parcels bridge)) octets))
      (values text parcel))))

(defmethod bridge-take-octets ((bridge loopback-bridge) parcel vectors)
  (let ((octets (gethash parcel (loopback-parcels bridge))))
    (remhash parcel (loopback-parcels bridge))
    (when vectors
      (unless octets
        (error "There is no parcel ~a." parcel))
      (mapc #'replace vectors octets))
    (values)))

(defun drop-results (bridge id)
  "Drop the queued and later results of the call ID."
  (remhash id (loopback-open-ids bridge))
  (setf (loopback-queue bridge)
        (loop for result in (loopback-queue bridge)
              if (equal id (first result))
                do (remhash (third result) (loopback-parcels bridge))
              else collect result)))

(defun make-emitter (bridge id)
  "Open the call ID and return its EMIT function."
  (let ((open-ids (loopback-open-ids bridge)))
    (setf (gethash id open-ids) t)
    (lambda (value &key octets more error)
      (when (gethash id open-ids)
        (let* ((more (and more (not error)))
               (result (if error
                           (failure-object "Error" error)
                           (object "ok" t "value" value "more" more))))
          (setf (gethash "kind" result) "result"
                (gethash "id" result) id)
          ;; Encoded first: a value JSON cannot carry is an error of the emitter.
          (multiple-value-bind (text parcel)
              (encode-with-octets bridge result (if error '() octets))
            (unless more
              (remhash id open-ids))
            (setf (loopback-queue bridge)
                  (append (loopback-queue bridge) (list (list id text parcel)))))))
      (values))))

(defun run-loopback-function (bridge name args id octets)
  "Call the registered function NAME. Return the answer and the octets it brings."
  (let ((entry (gethash name (loopback-functions bridge)))
        (octets (and octets (list octets))))
    (if (null entry)
        (failure-object "FunctionMissing" (format nil "no function ~a" name))
        (destructuring-bind (function . async) entry
          (push (cons name args) (loopback-recorded bridge))
          (cond ((and async id)
                 (apply function args (make-emitter bridge id) octets)
                 (object "ok" t))
                (async
                 (failure-object "Error" (format nil "~a answers later: it needs an id" name)))
                (id
                 (let ((emit (make-emitter bridge id)))
                   (multiple-value-bind (value octets) (apply function args octets)
                     (funcall emit value :octets octets)))
                 (object "ok" t))
                (t
                 (multiple-value-bind (value octets) (apply function args octets)
                   (values (object "ok" t "value" value) octets))))))))

(defun loopback-answer (bridge payload octets)
  "What the JavaScript side answers to PAYLOAD, a request with OCTETS beside it."
  (let ((id nil))
    ;; JavaScript's try and catch: an error is an answer, not a condition.
    (handler-case
        (let* ((request (or (decode-object payload)
                            (error "The request is not a JSON object.")))
               (name (gethash "fn" request))
               (args (gethash "args" request :null)))
          (setf id (gethash "id" request))
          (multiple-value-bind (answer octets)
              (cond ((equal name "bridge.functions")
                     (object "ok" t
                             "value" (coerce (loop for name being the hash-keys
                                                     of (loopback-functions bridge)
                                                   collect name)
                                             'vector)))
                    ((equal name "bridge.cancel")
                     (drop-results bridge (gethash "id" args))
                     (object "ok" t))
                    (t (run-loopback-function bridge name args id
                                              (or octets (octets-in request bridge)))))
            (values (encode-with-octets bridge answer octets))))
      (error (condition)
        (when id
          (drop-results bridge id))
        (encode (condition-failure condition))))))

(defmethod bridge-call ((bridge loopback-bridge) name payload)
  (declare (ignore name))               ; it is in PAYLOAD, as "fn"
  (loopback-answer bridge payload '()))

(defmethod bridge-call-octets ((bridge loopback-bridge) name payload octets)
  (declare (ignore name))
  (loopback-answer bridge payload (copy-octets octets)))

(defun loopback-pump (bridge &key limit)
  "Deliver the queued results of BRIDGE through HANDLE-MESSAGE, oldest first,
those queued meanwhile included, until none is left or LIMIT were delivered. A
failure answer does not stop it. Return the number delivered."
  (loop for count from 0
        while (and (loopback-queue bridge)
                   (or (null limit) (< count limit)))
        do (destructuring-bind (id text parcel) (pop (loopback-queue bridge))
             (declare (ignore id))
             (handle-message text :bridge bridge)
             ;; Octets nobody took: the call was not pending.
             (remhash parcel (loopback-parcels bridge)))
        finally (return count)))
