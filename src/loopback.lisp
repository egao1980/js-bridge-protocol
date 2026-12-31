(in-package #:js-bridge-protocol)

;;; A JavaScript side in plain Lisp, for tests and development, and the reference
;;; for a real one: it sees and answers the same texts.

(defclass loopback-bridge (js-bridge)
  ((functions :initform (make-hash-table :test 'equal) :reader loopback-functions
              :documentation "Name -> (function . async-p).")
   (calls :initform '() :accessor loopback-recorded
          :documentation "(name . args), newest first.")
   (queue :initform '() :accessor loopback-queue
          :documentation "(id . message text), oldest first.")
   (open-ids :initform (make-hash-table :test 'equal) :reader loopback-open-ids
             :documentation "The ids of the calls that may still emit."))
  (:documentation "A bridge whose JavaScript functions are Lisp functions."))

(defun make-loopback-bridge ()
  "A LOOPBACK-BRIDGE with no functions but the built-in ones."
  (make-instance 'loopback-bridge))

(defmethod bridge-name ((bridge loopback-bridge))
  "loopback")

(defun loopback-register (bridge name function &key async)
  "Make FUNCTION the JavaScript function NAME of BRIDGE. Return NAME.

FUNCTION takes the decoded args and returns the value; an error it signals is
the failure. With ASYNC it takes the args and a function EMIT, to be called now
or later, (funcall emit value &key more error): that queues one result for
LOOPBACK-PUMP. MORE keeps the call open; ERROR, a message string, fails it."
  (check-type name string)
  (setf (gethash name (loopback-functions bridge)) (cons function (and async t)))
  name)

(defun loopback-calls (bridge)
  "The calls BRIDGE got, a fresh list of (name . args), oldest first."
  (reverse (loopback-recorded bridge)))

(defun drop-results (bridge id)
  "Drop the queued and later results of the call ID."
  (remhash id (loopback-open-ids bridge))
  (setf (loopback-queue bridge)
        (remove id (loopback-queue bridge) :key #'car :test #'equal)))

(defun make-emitter (bridge id)
  "Open the call ID and return its EMIT function."
  (let ((open-ids (loopback-open-ids bridge)))
    (setf (gethash id open-ids) t)
    (lambda (value &key more error)
      (when (gethash id open-ids)
        (let* ((more (and more (not error)))
               (result (if error
                           (failure-object "Error" error)
                           (object "ok" t "value" value "more" more))))
          (setf (gethash "kind" result) "result"
                (gethash "id" result) id)
          ;; Encoded first: a value JSON cannot carry is an error of the emitter.
          (let ((text (encode result)))
            (unless more
              (remhash id open-ids))
            (setf (loopback-queue bridge)
                  (append (loopback-queue bridge) (list (cons id text)))))))
      (values))))

(defun run-loopback-function (bridge name args id)
  "Call the registered function NAME. Return the answer."
  (let ((entry (gethash name (loopback-functions bridge))))
    (if (null entry)
        (failure-object "FunctionMissing" (format nil "no function ~a" name))
        (destructuring-bind (function . async) entry
          (push (cons name args) (loopback-recorded bridge))
          (cond ((and async id)
                 (funcall function args (make-emitter bridge id))
                 (object "ok" t))
                (async
                 (failure-object "Error" (format nil "~a answers later: it needs an id" name)))
                (id
                 (funcall (make-emitter bridge id) (funcall function args))
                 (object "ok" t))
                (t (object "ok" t "value" (funcall function args))))))))

(defmethod bridge-call ((bridge loopback-bridge) name payload)
  (declare (ignore name))               ; it is in PAYLOAD, as "fn"
  (let ((id nil))
    ;; JavaScript's try and catch: an error is an answer, not a condition.
    (handler-case
        (let* ((request (or (decode-object payload)
                            (error "The request is not a JSON object.")))
               (name (gethash "fn" request))
               (args (gethash "args" request :null)))
          (setf id (gethash "id" request))
          (encode
           (cond ((equal name "bridge.functions")
                  (object "ok" t
                          "value" (coerce (loop for name being the hash-keys
                                                  of (loopback-functions bridge)
                                                collect name)
                                          'vector)))
                 ((equal name "bridge.cancel")
                  (drop-results bridge (gethash "id" args))
                  (object "ok" t))
                 (t (run-loopback-function bridge name args id)))))
      (error (condition)
        (when id
          (drop-results bridge id))
        (encode (condition-failure condition))))))

(defun loopback-pump (bridge &key limit)
  "Deliver the queued results of BRIDGE through HANDLE-MESSAGE, oldest first,
those queued meanwhile included, until none is left or LIMIT were delivered. A
failure answer does not stop it. Return the number delivered."
  (loop for count from 0
        while (and (loopback-queue bridge)
                   (or (null limit) (< count limit)))
        do (handle-message (cdr (pop (loopback-queue bridge))) :bridge bridge)
        finally (return count)))
