(in-package #:js-bridge-protocol/tests)

;;; Host to Lisp: HANDLE-MESSAGE, the one function the VM glue calls for
;;; each message, and the operations it dispatches to.

(defmacro with-operations ((&rest names) &body body)
  "Run BODY, then remove the operations NAMES."
  `(unwind-protect (progn ,@body)
     (dolist (name ',names) (bridge:remove-operation name))))

(deftest a-call-message-runs-an-operation
  (with-operations ("t.greet" "t.sum")
    (bridge:define-operation "t.greet" (args)
      (format nil "hello, ~a" (field args "name")))
    (bridge:register-operation "t.sum" (lambda (args) (reduce #'+ args)))
    (let* ((b (bridge:make-loopback-bridge))
           (reply (answer (bridge:handle-message
                           (message "kind" "call" "id" 7 "op" "t.greet" "args" (obj "name" "page"))
                           :bridge b))))
      (ok (eq t (field reply "ok")))
      (ok (eql 7 (field reply "id")))
      (ok (equal "hello, page" (field reply "value")))
      (testing "the id is echoed whatever it is, and may be absent"
        (let ((r (answer (bridge:handle-message
                          (message "kind" "call" "id" "abc" "op" "t.sum" "args" (vector 1 2 3))
                          :bridge b))))
          (ok (equal "abc" (field r "id")))
          (ok (eql 6 (field r "value"))))
        (let ((r (answer (bridge:handle-message
                          (message "kind" "call" "op" "t.sum" "args" (vector 4))
                          :bridge b))))
          (ok (null (nth-value 1 (gethash "id" r))))
          (ok (eql 4 (field r "value"))))))))

(deftest an-operation-runs-with-the-bridge-bound
  (with-operations ("t.title")
    (let ((b (bridge:make-loopback-bridge))
          (bridge:*js-bridge* nil))
      (bridge:loopback-register b "page.title" (lambda (args) (declare (ignore args)) "Demo"))
      (bridge:define-operation "t.title" (args)
        (declare (ignore args))
        (string-upcase (bridge:js-call "page.title" :null)))
      (let ((reply (answer (bridge:handle-message (message "kind" "call" "op" "t.title") :bridge b))))
        (ok (equal "DEMO" (field reply "value")))))))

(deftest the-operation-registry
  (with-operations ("t.b" "t.a")
    (ok (equal "t.b" (bridge:register-operation "t.b" #'identity)))
    (bridge:register-operation "t.a" #'identity)
    (ok (eq #'identity (bridge:find-operation "t.b")))
    (ok (null (bridge:find-operation "T.B")) "names are case sensitive")
    (ok (null (bridge:find-operation "t.none")))
    (let ((names (bridge:operation-names)))
      (ok (member "t.a" names :test #'equal))
      (ok (< (position "t.a" names :test #'equal) (position "t.b" names :test #'equal))
          "sorted"))
    (ok (eq t (bridge:remove-operation "t.b")))
    (ok (null (bridge:remove-operation "t.b")))
    (ok (null (bridge:find-operation "t.b")))))

(deftest an-error-in-an-operation-is-an-answer
  (with-operations ("t.car")
    (bridge:define-operation "t.car" (args)
      (error 'type-error :datum args :expected-type 'list))
    (let* ((b (bridge:make-loopback-bridge))
           (seen '())
           (reply (let ((bridge:*operation-error-hook* (lambda (c) (push c seen))))
                    (answer (bridge:handle-message
                             (message "kind" "call" "id" 1 "op" "t.car" "args" 5)
                             :bridge b)))))
      (ok (null (field reply "ok")))
      (ok (eql 1 (field reply "id")))
      (ok (equal "TYPE-ERROR" (field (field reply "error") "name")))
      (ok (stringp (field (field reply "error") "message")))
      (ok (= 1 (length seen)) "the hook saw the condition")
      (ok (typep (first seen) 'type-error)))))

(deftest the-hook-may-answer-with-use-value
  (with-operations ("t.car")
    (bridge:define-operation "t.car" (args) (car args))
    (let* ((b (bridge:make-loopback-bridge))
           (reply (let ((bridge:*operation-error-hook* (lambda (c) (use-value "fallback" c))))
                    (answer (bridge:handle-message
                             (message "kind" "call" "op" "t.car" "args" 5)
                             :bridge b)))))
      (ok (eq t (field reply "ok")))
      (ok (equal "fallback" (field reply "value"))))))

(deftest an-unknown-operation
  (let* ((b (bridge:make-loopback-bridge))
         (seen '())
         (reply (let ((bridge:*operation-error-hook* (lambda (c) (push c seen))))
                  (answer (bridge:handle-message
                           (message "kind" "call" "id" 2 "op" "t.missing")
                           :bridge b)))))
    (ok (null (field reply "ok")))
    (ok (eql 2 (field reply "id")))
    (ok (equal "UNKNOWN-OPERATION" (field (field reply "error") "name")))
    (ok (search "t.missing" (field (field reply "error") "message")))
    (ok (typep (first seen) 'bridge:unknown-operation))
    (ok (typep (first seen) 'bridge:js-bridge-error))
    (ok (equal "t.missing" (bridge:unknown-operation-name (first seen))))))

(deftest a-message-that-is-not-one
  (let ((b (bridge:make-loopback-bridge)))
    (dolist (text (list "not json" "[1]" "{}" (message "kind" "dance") (message "kind" "call")))
      (let* ((seen '())
             (reply (let ((bridge:*operation-error-hook* (lambda (c) (push c seen))))
                      (answer (bridge:handle-message text :bridge b)))))
        (ok (null (field reply "ok")) (format nil "~s" text))
        (ok (equal "BAD-MESSAGE" (field (field reply "error") "name")))
        (ok (typep (first seen) 'bridge:bad-message))
        (ok (equal text (bridge:bad-message-text (first seen))))))))

(deftest a-value-json-cannot-carry-is-an-error-answer
  (with-operations ("t.odd")
    (bridge:define-operation "t.odd" (args) (declare (ignore args)) #'car)
    (let* ((b (bridge:make-loopback-bridge))
           (reply (answer (bridge:handle-message (message "kind" "call" "id" 3 "op" "t.odd") :bridge b))))
      (ok (null (field reply "ok")))
      (ok (eql 3 (field reply "id")))
      (ok (stringp (field (field reply "error") "name"))))))

(deftest an-error-in-a-result-callback-is-an-answer-too
  (let ((b (bridge:make-loopback-bridge))
        (seen '()))
    (bridge:loopback-register b "t.async"
                              (lambda (args emit) (declare (ignore args)) (funcall emit 1))
                              :async t)
    (bridge:js-call-async "t.async" :null
                          (lambda (v) (declare (ignore v)) (error "callback broke"))
                          :bridge b)
    (testing "through the pump: it goes on"
      (let ((bridge:*operation-error-hook* (lambda (c) (push c seen))))
        (ok (= 1 (bridge:loopback-pump b))))
      (ok (= 1 (length seen)))
      (ok (search "callback broke" (princ-to-string (first seen))))
      (ok (null (bridge:pending-calls :bridge b))))
    (testing "a failed result with no error callback is signalled inside the entry"
      (setf seen '())
      (let* ((pending (bridge:js-call-async "t.async" :null #'identity :bridge b))
             (reply (let ((bridge:*operation-error-hook* (lambda (c) (push c seen))))
                      (answer (bridge:handle-message
                               (message "kind" "result" "id" (bridge:pending-call-id pending)
                                        "ok" nil
                                        "error" (obj "name" "AbortError" "message" "gone"))
                               :bridge b)))))
        (ok (null (field reply "ok")))
        (ok (equal "JS-CALL-ERROR" (field (field reply "error") "name")))
        (ok (typep (first seen) 'bridge:js-call-error))
        (ok (equal "AbortError" (bridge:js-call-error-name (first seen))))))))
