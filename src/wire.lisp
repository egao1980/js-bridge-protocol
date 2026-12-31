(in-package #:js-bridge-protocol)

;;; The JSON texts that cross the boundary. Only this file calls JSON-PROTOCOL.

(defun object (&rest plist)
  "A JSON object from PLIST, string keys and values."
  (let ((object (make-hash-table :test 'equal)))
    (loop for (key value) on plist by #'cddr
          do (setf (gethash key object) value))
    object))

(defun encode (value)
  (json-protocol:encode value))

(defun decode-object (text)
  "The JSON object TEXT holds, or NIL when it holds none."
  (let ((value (and (stringp text)
                    (handler-case (json-protocol:decode text)
                      (json-protocol:json-error () nil)))))
    (and (hash-table-p value) value)))

(defun octet-vector (value)
  "VALUE, a vector of octets, as a simple one: itself when it is."
  (etypecase value
    ((simple-array (unsigned-byte 8) (*)) value)
    ((vector (unsigned-byte 8))
     (replace (make-array (length value) :element-type '(unsigned-byte 8)) value))))

(defun base64-texts (vectors)
  (map 'vector (lambda (octets) (encoding-protocol:encode octets :encoding :base64)) vectors))

(defun request-text (name payload id &optional octets)
  "The request for the JavaScript function NAME. ID is NIL in a synchronous one. OCTETS,
a list of vectors, go into the text."
  (let ((request (object "fn" name "args" payload)))
    (when id
      (setf (gethash "id" request) id))
    (when octets
      (setf (gethash "octets" request) (base64-texts octets)))
    (encode request)))

(defun failure-object (name message)
  (object "ok" nil "error" (object "name" name "message" message)))

(defun condition-failure (condition)
  "The failure that tells of CONDITION: its type name and its report. A report
that signals an error is left empty."
  (let ((type (type-of condition)))
    (failure-object (if (symbolp type) (symbol-name type) (princ-to-string type))
                    (handler-case (princ-to-string condition)
                      (error () "")))))

(defun js-failure (function error)
  "The condition for the \"error\" member ERROR of a failure of FUNCTION, not
signalled. JavaScript can throw anything, so what is missing gets a default."
  (flet ((text (key default)
           (let ((value (and (hash-table-p error) (gethash key error))))
             (if (stringp value) value default))))
    (let ((name (text "name" "Error")))
      (make-condition (if (string= name "FunctionMissing")
                          'js-function-missing
                          'js-call-error)
                      :function function :name name :message (text "message" "")))))

(defun take-parcel (bridge parcel lengths)
  "The vectors, of LENGTHS, that the JavaScript side keeps under PARCEL. It forgets them,
whatever happens here."
  (let ((taken nil))
    (unwind-protect
         (let ((vectors (map 'list (lambda (length)
                                     (make-array length :element-type '(unsigned-byte 8)))
                             lengths)))
           (bridge-take-octets bridge parcel vectors)
           (setf taken t)
           vectors)
      (unless taken
        (bridge-take-octets bridge parcel '())))))

(defun octets-in (object bridge)
  "The octet vectors that OBJECT, a request, an answer or a result message, brings: a
fresh list and T, or NIL and NIL when they are malformed."
  (let ((member (gethash "octets" object '())))
    (cond ((null member)
           (values '() t))
          ((hash-table-p member)
           (let ((parcel (gethash "parcel" member))
                 (lengths (gethash "lengths" member)))
             (if (and parcel (vectorp lengths) (every (lambda (n) (typep n '(integer 0))) lengths))
                 (values (take-parcel bridge parcel lengths) t)
                 (values nil nil))))
          ((and (vectorp member) (every #'stringp member))
           (handler-case
               (values (map 'list (lambda (text) (encoding-protocol:decode text :encoding :base64))
                            member)
                       t)
             (encoding-protocol:encoding-error () (values nil nil))))
          (t (values nil nil)))))

(defun outcome (object function bridge)
  "What OBJECT, an answer or a result message for FUNCTION, says: :VALUE, the value and
its octets, :FAILURE and the condition, or NIL when it is malformed."
  (let ((ok (gethash "ok" object :absent)))
    (case ok
      ((t) (multiple-value-bind (octets well-formed) (octets-in object bridge)
             (if well-formed
                 (values :value (gethash "value" object :null) octets)
                 nil)))
      ((nil) (values :failure (js-failure function (gethash "error" object))))
      (t nil))))
