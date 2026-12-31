(in-package #:js-bridge-protocol)

;;; The conditions of the brief's table, and RETRY. USE-VALUE is the CLHS one.

(define-condition js-bridge-error (error)
  ()
  (:documentation "The root of the errors of this package."))

(define-condition no-js-bridge (js-bridge-error)
  ()
  (:report "There is no JavaScript bridge: none was given and *JS-BRIDGE* is NIL.")
  (:documentation "A call with no bridge. Restart USE-VALUE: a bridge, and the
call goes on with it."))

(define-condition js-call-error (js-bridge-error)
  ((function :initarg :function :reader js-call-error-function)
   (name :initarg :name :reader js-call-error-name)
   (message :initarg :message :reader js-call-error-message))
  (:report (lambda (condition stream)
             (format stream "The JavaScript function ~a failed: ~a: ~a"
                     (js-call-error-function condition)
                     (js-call-error-name condition)
                     (js-call-error-message condition))))
  (:documentation "A JavaScript function failed. Restarts, where a call signals
it: RETRY calls again, USE-VALUE gives the value the call returns."))

(define-condition js-function-missing (js-call-error)
  ()
  (:documentation "The JavaScript side has no function of that name."))

(define-condition bad-answer (js-bridge-error)
  ((text :initarg :text :reader bad-answer-text))
  (:report (lambda (condition stream)
             (format stream "The JavaScript side gave an answer that is not an envelope: ~s"
                     (bad-answer-text condition))))
  (:documentation "BRIDGE-CALL returned something that is not an answer."))

(define-condition bad-message (js-bridge-error)
  ((text :initarg :text :reader bad-message-text))
  (:report (lambda (condition stream)
             (format stream "Not a message: ~s" (bad-message-text condition))))
  (:documentation "HANDLE-MESSAGE got a text that is not a message. Signalled
inside HANDLE-MESSAGE only."))

(define-condition unknown-operation (js-bridge-error)
  ((name :initarg :name :reader unknown-operation-name))
  (:report (lambda (condition stream)
             (format stream "There is no operation named ~s"
                     (unknown-operation-name condition))))
  (:documentation "A call message names an operation that is not registered.
Signalled inside HANDLE-MESSAGE only, where USE-VALUE answers the message."))

(setf (documentation 'js-call-error-function 'function)
      "The name of the JavaScript function that failed."
      (documentation 'js-call-error-name 'function)
      "The name of the JavaScript error, a string: \"TypeError\"."
      (documentation 'js-call-error-message 'function)
      "The message of the JavaScript error, a string."
      (documentation 'bad-answer-text 'function)
      "The answer as BRIDGE-CALL returned it."
      (documentation 'bad-message-text 'function)
      "The message as HANDLE-MESSAGE got it."
      (documentation 'unknown-operation-name 'function)
      "The name the message asked for.")

(defun retry (&optional condition)
  "Invoke the innermost restart named RETRY that applies to CONDITION: the
JavaScript function is called again. Return NIL when there is none."
  (let ((restart (find-restart 'retry condition)))
    (when restart
      (invoke-restart restart))))

(defun prompt-for (what)
  "Ask for WHAT on *QUERY-IO*: the argument list of an interactive restart."
  (format *query-io* "~&~a (evaluated): " what)
  (force-output *query-io*)
  (list (eval (read *query-io*))))
