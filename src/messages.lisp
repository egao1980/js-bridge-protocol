(in-package #:js-bridge-protocol)

;;; Host to Lisp: the operations and the one entry.

(defvar *operations* (make-hash-table :test 'equal)
  "Name -> function of one argument.")

(defun register-operation (name function)
  "Let the host call FUNCTION, of one argument, as NAME, a case-sensitive
string. Replaces an operation of that name. Return NAME."
  (check-type name string)
  (check-type function function)
  (setf (gethash name *operations*) function)
  name)

(defun find-operation (name)
  "The function of the operation NAME, or NIL."
  (values (gethash name *operations*)))

(defun remove-operation (name)
  "Remove the operation NAME. Return T when there was one, else NIL."
  (and (remhash name *operations*) t))

(defun operation-names ()
  "The names of the operations, sorted."
  (sort (loop for name being the hash-keys of *operations* collect name)
        #'string<))

(defun run-operation (message text)
  "The value the operation of MESSAGE, a call, returns."
  (let* ((name (gethash "op" message))
         (function (if (stringp name)
                       (find-operation name)
                       (error 'bad-message :text text))))
    (unless function
      (error 'unknown-operation :name name))
    (values (funcall function (gethash "args" message :null)))))

(defun deliver-result (message text)
  "Give MESSAGE, a result, to its pending call. Return the answer."
  (multiple-value-bind (id id-p) (gethash "id" message)
    (unless id-p
      (error 'bad-message :text text))
    (let* ((table (and *js-bridge* (bridge-pending *js-bridge*)))
           (pending (and table (gethash id table))))
      (if (null pending)
          (object "ok" t "stale" t)
          (multiple-value-bind (kind datum octets)
              (outcome message (pending-call-function pending) *js-bridge*)
            (unless kind
              (error 'bad-message :text text))
            ;; The call stops being pending before its last callback runs.
            (unless (and (eq kind :value) (eq t (gethash "more" message)))
              (remhash id table))
            (cond ((and (eq kind :value) octets)
                   (funcall (pending-callback pending) datum octets))
                  ((eq kind :value)
                   (funcall (pending-callback pending) datum))
                  ((pending-error-callback pending)
                   (funcall (pending-error-callback pending) datum))
                  (t (error datum)))
            (object "ok" t))))))

(defun call-error-hook (condition)
  "Show CONDITION to *OPERATION-ERROR-HOOK*. An error of the hook itself is
dropped: the message is answered with CONDITION."
  (when *operation-error-hook*
    (handler-case (funcall *operation-error-hook* condition)
      (error () nil))))

(defun handle-message (text &key (bridge *js-bridge*))
  "The one function the host calls: do what the message TEXT says, with
*JS-BRIDGE* bound to BRIDGE, and return the text of the answer.

No ERROR leaves it: an unhandled one is shown to *OPERATION-ERROR-HOOK*, before
unwinding, and is then answered as a failure. The restart USE-VALUE answers the
message with a value instead. Other conditions pass."
  (let ((*js-bridge* bridge)
        (id nil)
        (id-p nil)
        (encoding nil)
        (hook-done nil))
    (flet ((with-id (answer)
             (when id-p
               (setf (gethash "id" answer) id))
             answer))
      (block entry
        (handler-bind
            ((error (lambda (condition)
                      ;; ENCODE has a USE-VALUE of its own. A hook that gives it
                      ;; one more value JSON cannot carry is not asked again.
                      (unless hook-done
                        (setf hook-done encoding)
                        (call-error-hook condition))
                      (return-from entry
                        (encode (with-id (condition-failure condition)))))))
          (let ((answer
                  (restart-case
                      (let* ((message (or (decode-object text)
                                          (error 'bad-message :text text)))
                             (kind (gethash "kind" message)))
                        (setf (values id id-p) (gethash "id" message))
                        (cond ((equal kind "call")
                               (with-id (object "ok" t "value" (run-operation message text))))
                              ((equal kind "result")
                               (deliver-result message text))
                              (t (error 'bad-message :text text))))
                    (use-value (value)
                      :report "Answer the message with a value."
                      :interactive (lambda () (prompt-for "Value"))
                      (with-id (object "ok" t "value" value))))))
            (setf encoding t)
            (encode answer)))))))
