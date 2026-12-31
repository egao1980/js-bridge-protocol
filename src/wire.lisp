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

(defun request-text (name payload id)
  "The request for the JavaScript function NAME. ID is NIL in a synchronous one."
  (let ((request (object "fn" name "args" payload)))
    (when id
      (setf (gethash "id" request) id))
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

(defun outcome (object function)
  "What OBJECT, an answer or a result message for FUNCTION, says: :VALUE and the
value, :FAILURE and the condition, or NIL when \"ok\" is not a boolean."
  (let ((ok (gethash "ok" object :absent)))
    (case ok
      ((t) (values :value (gethash "value" object :null)))
      ((nil) (values :failure (js-failure function (gethash "error" object))))
      (t nil))))
