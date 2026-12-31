(defpackage #:js-bridge-protocol/tests
  (:use #:cl #:rove)
  (:local-nicknames (#:bridge #:js-bridge-protocol)
                    (#:json #:json-protocol)))
(in-package #:js-bridge-protocol/tests)

(defvar *sink* nil
  "Receives results of calls made only for their conditions, so no compiler
drops the call.")

(defun obj (&rest plist)
  "An EQUAL hash table from PLIST (string keys): a JSON object."
  (let ((table (make-hash-table :test 'equal)))
    (loop for (key value) on plist by #'cddr
          do (setf (gethash key table) value))
    table))

(defun field (object key)
  (gethash key object))

(defun answer (text)
  "TEXT, the text HANDLE-MESSAGE returned, decoded."
  (json:decode text))

(defun message (&rest plist)
  "The text of the message whose members are PLIST."
  (json:encode (apply #'obj plist)))

;;; A bridge whose JavaScript side is a Lisp function of the request text:
;;; for checking what reaches BRIDGE-CALL and what an odd answer does.
(defclass scripted-bridge (bridge:js-bridge)
  ((reply :initarg :reply :accessor scripted-reply)
   (seen :initform '() :accessor scripted-seen)))

(defmethod bridge:bridge-call ((bridge scripted-bridge) name payload)
  (push (cons name payload) (scripted-seen bridge))
  (funcall (scripted-reply bridge) name payload))

(defmethod bridge:bridge-name ((bridge scripted-bridge))
  "scripted")
