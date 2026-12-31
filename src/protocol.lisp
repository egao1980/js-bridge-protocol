(in-package #:js-bridge-protocol)

;;; The shape of the contract. The brief is cl-stack docs/capabilities/js-bridge.md.

(defclass js-bridge ()
  ((last-id :initform 0 :accessor bridge-last-id
            :documentation "The id given out last; ids only grow.")
   (pending :initform (make-hash-table) :reader bridge-pending
            :documentation "Id -> PENDING-CALL."))
  (:documentation "The JavaScript host of this image. A VM glue subclasses it
and gives BRIDGE-CALL a method."))

(defvar *js-bridge* nil
  "The bridge calls go to when none is named. NIL: NO-JS-BRIDGE.")

(defvar *operation-error-hook* nil
  "NIL, or a function of one condition. HANDLE-MESSAGE calls it for an ERROR
that nothing handled, in the dynamic context of the error, before it answers
with the failure. It may invoke USE-VALUE to answer with a value instead.")

(defgeneric bridge-call (bridge name payload)
  (:documentation "The one primitive: call the JavaScript side of BRIDGE
synchronously. NAME is the function's name, PAYLOAD the request as JSON text;
returns the answer as JSON text."))

(defgeneric bridge-name (bridge)
  (:documentation "A short string naming the kind of BRIDGE: \"loopback\", \"miser\"."))

;;; Octets beside the JSON value. A bridge with no methods for these three carries them as
;;; base64 in the JSON text.

(defgeneric bridge-octets-p (bridge)
  (:documentation "True when BRIDGE moves octet vectors itself, with BRIDGE-CALL-OCTETS
and BRIDGE-TAKE-OCTETS. When it does not, they travel as base64.")
  (:method ((bridge js-bridge)) nil))

(defgeneric bridge-call-octets (bridge name payload octets)
  (:documentation "BRIDGE-CALL with OCTETS, a list of simple octet vectors, beside the
payload. JavaScript gets copies: the vectors are the caller's again on return."))

(defgeneric bridge-take-octets (bridge parcel vectors)
  (:documentation "Fill VECTORS, a list of fresh simple octet vectors, with the octets that
JavaScript keeps under PARCEL, and let it forget them. With no VECTORS it only forgets
them, if it has them. PARCEL and the lengths come from an answer or a message."))

(defmacro with-js-bridge ((bridge) &body body)
  "Run BODY with *JS-BRIDGE* bound to BRIDGE."
  `(let ((*js-bridge* ,bridge))
     ,@body))

(defmacro define-operation (name (argument) &body body)
  "Register under NAME, a string, an operation the host can call: a function
of one ARGUMENT, the decoded args of the message, whose value is the answer."
  `(register-operation ,name (lambda (,argument) ,@body)))
