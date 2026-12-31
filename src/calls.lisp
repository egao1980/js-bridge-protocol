(in-package #:js-bridge-protocol)

;;; Lisp to JavaScript, over BRIDGE-CALL.

(defun ensure-bridge (bridge)
  (or bridge
      (restart-case (error 'no-js-bridge)
        (use-value (bridge)
          :report "Use a bridge."
          :interactive (lambda () (prompt-for "Bridge"))
          bridge))))

(defun exchange (bridge name payload id octets)
  "Send one request. Return its value, NIL and the octets that came with it, or NIL and
the JS-CALL-ERROR, for the caller to signal among its restarts."
  (let* ((text (if (and octets (bridge-octets-p bridge))
                   (bridge-call-octets bridge name (request-text name payload id) octets)
                   (bridge-call bridge name (request-text name payload id octets))))
         (answer (decode-object text)))
    (multiple-value-bind (kind datum octets) (and answer (outcome answer name bridge))
      (ecase kind
        (:value (values datum nil octets))
        (:failure (values nil datum))
        ((nil) (error 'bad-answer :text text))))))

(defun octet-vectors (octets)
  "OCTETS, the argument of a call, checked: a list of simple octet vectors."
  (check-type octets list)
  (mapcar #'octet-vector octets))

(defun js-call (name payload &key octets (bridge *js-bridge*))
  "Call the JavaScript function NAME with PAYLOAD, any value JSON can carry
(:NULL for none), and return its decoded value. A failure is a JS-CALL-ERROR,
with the restarts RETRY and USE-VALUE.

OCTETS is a list of octet vectors that go along; the function gets copies. The
second value is a fresh list of the octet vectors the function returned."
  (let ((bridge (ensure-bridge bridge))
        (octets (octet-vectors octets)))
    (loop
      (multiple-value-bind (value failure result-octets) (exchange bridge name payload nil octets)
        (unless failure
          (return (values value result-octets)))
        (restart-case (error failure)
          (retry ()
            :report "Call the JavaScript function again.")
          (use-value (value)
            :report "Return a value from the call."
            :interactive (lambda () (prompt-for "Value"))
            (return value)))))))

(defclass pending-call ()
  ((id :initarg :id)
   (function :initarg :function)
   (callback :initarg :callback :reader pending-callback)
   (error-callback :initarg :error-callback :reader pending-error-callback))
  (:documentation "A call whose results are still to come. JS-CALL-ASYNC
returns it."))

;; Plain functions: BRIDGE-CALL and BRIDGE-NAME are the only generic functions
;; this package exports.

(defun pending-call-id (pending)
  "The id of PENDING, a positive integer, unique per bridge."
  (slot-value pending 'id))

(defun pending-call-function (pending)
  "The name of the JavaScript function PENDING called."
  (slot-value pending 'function))

(defmethod print-object ((pending pending-call) stream)
  (print-unreadable-object (pending stream :type t)
    (format stream "~a ~a" (pending-call-id pending) (pending-call-function pending))))

(defun js-call-async (name payload callback
                      &key octets error-callback (bridge *js-bridge*))
  "Start the JavaScript function NAME with PAYLOAD and return a PENDING-CALL.
Each result calls CALLBACK with its value, later, inside HANDLE-MESSAGE. A
failed result calls ERROR-CALLBACK with a JS-CALL-ERROR, or signals it there
when ERROR-CALLBACK is NIL.

OCTETS is a list of octet vectors that go along, as for JS-CALL. A result that
brings octets calls CALLBACK with a second argument, the list of its vectors.

A call that cannot start signals as JS-CALL does and nothing is pending: RETRY
starts it again, with a new id; USE-VALUE returns its value from JS-CALL-ASYNC
in place of the pending call."
  (let ((bridge (ensure-bridge bridge))
        (octets (octet-vectors octets)))
    (loop
      (let* ((id (incf (bridge-last-id bridge)))
             (failure (nth-value 1 (exchange bridge name payload id octets))))
        ;; No result can come before the answer (JavaScript never calls Lisp
        ;; during a BRIDGE-CALL), so the call is entered only now.
        (unless failure
          (return (setf (gethash id (bridge-pending bridge))
                        (make-instance 'pending-call
                                       :id id :function name :callback callback
                                       :error-callback error-callback))))
        (restart-case (error failure)
          (retry ()
            :report "Start the JavaScript function again.")
          (use-value (value)
            :report "Return a value in place of the pending call."
            :interactive (lambda () (prompt-for "Value"))
            (return value)))))))

(defun pending-calls (&key (bridge *js-bridge*))
  "A fresh list of the calls of BRIDGE whose last result is still to come,
oldest first."
  (sort (loop for pending being the hash-values of (bridge-pending (ensure-bridge bridge))
              collect pending)
        #'< :key #'pending-call-id))

(defun cancel-js-call (pending &key (bridge *js-bridge*))
  "Forget PENDING and tell the JavaScript side; later results are dropped.
Return T, or NIL when it was not pending on BRIDGE. The call is forgotten also
when the JavaScript side fails to cancel, which signals as JS-CALL does."
  (let* ((bridge (ensure-bridge bridge))
         (table (bridge-pending bridge))
         (id (pending-call-id pending)))
    (when (eq pending (gethash id table))
      (remhash id table)
      (js-call "bridge.cancel" (object "id" id) :bridge bridge)
      t)))

(defun js-functions (&key (bridge *js-bridge*))
  "The names of the functions the JavaScript side of BRIDGE has, sorted."
  (sort (coerce (js-call "bridge.functions" :null :bridge bridge) 'list)
        #'string<))
