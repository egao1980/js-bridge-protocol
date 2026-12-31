(in-package #:js-bridge-protocol/tests)

;;; Lisp to JavaScript, synchronous: JS-CALL over the one primitive BRIDGE-CALL.

(deftest a-call-returns-the-decoded-value
  (let ((b (bridge:make-loopback-bridge)))
    (bridge:loopback-register b "math.add"
                              (lambda (args) (+ (field args "a") (field args "b"))))
    (bridge:loopback-register b "echo" #'identity)
    (ok (= 5 (bridge:js-call "math.add" (obj "a" 2 "b" 3) :bridge b)))
    (ok (equal "héllo 世界" (bridge:js-call "echo" "héllo 世界" :bridge b)))
    (ok (equalp #(1 "x" t) (bridge:js-call "echo" (vector 1 "x" t) :bridge b)))
    (ok (eq :null (bridge:js-call "echo" :null :bridge b)) "JSON null is :NULL")
    (testing "the calls are recorded, oldest first, as (name . args)"
      (let ((calls (bridge:loopback-calls b)))
        (ok (= 4 (length calls)))
        (ok (equal "math.add" (car (first calls))))
        (ok (= 2 (field (cdr (first calls)) "a")))))
    (ok (equal "loopback" (bridge:bridge-name b)))))

(deftest the-current-bridge-is-a-special
  (let ((b (bridge:make-loopback-bridge)))
    (bridge:loopback-register b "one" (lambda (args) (declare (ignore args)) 1))
    (bridge:with-js-bridge (b)
      (ok (eq b bridge:*js-bridge*))
      (ok (= 1 (bridge:js-call "one" :null))))
    (ok (typep b 'bridge:js-bridge))
    (ok (typep b 'bridge:loopback-bridge))))

(deftest the-request-and-the-answer-are-json-text
  (let ((b (make-instance 'scripted-bridge
                          :reply (lambda (name payload)
                                   (declare (ignore name payload))
                                   "{\"ok\":true,\"value\":[1,2]}"))))
    (ok (equalp #(1 2) (bridge:js-call "page.title" (obj "k" "v") :bridge b)))
    (destructuring-bind (name . payload) (first (scripted-seen b))
      (ok (equal "page.title" name))
      (ok (stringp payload))
      (let ((request (json:decode payload)))
        (ok (equal "page.title" (field request "fn")))
        (ok (equal "v" (field (field request "args") "k")))
        (ok (null (nth-value 1 (gethash "id" request)))
            "a synchronous request has no id")))
    (testing "an answer with no value is null"
      (setf (scripted-reply b) (lambda (n p) (declare (ignore n p)) "{\"ok\":true}"))
      (ok (eq :null (bridge:js-call "x" :null :bridge b))))))

(deftest a-javascript-failure-is-a-condition
  (let ((b (bridge:make-loopback-bridge)))
    (bridge:loopback-register b "boom" (lambda (args) (declare (ignore args)) (error "it broke")))
    (ok (signals (setf *sink* (bridge:js-call "boom" :null :bridge b)) 'bridge:js-call-error))
    (handler-case (setf *sink* (bridge:js-call "boom" :null :bridge b))
      (bridge:js-call-error (c)
        (ok (typep c 'bridge:js-bridge-error))
        (ok (typep c 'error))
        (ok (equal "boom" (bridge:js-call-error-function c)))
        (ok (equal "SIMPLE-ERROR" (bridge:js-call-error-name c)))
        (ok (equal "it broke" (bridge:js-call-error-message c)))
        (ok (search "boom" (princ-to-string c)))
        (ok (search "it broke" (princ-to-string c)))))))

(deftest a-missing-function-has-its-own-condition
  (let ((b (bridge:make-loopback-bridge)))
    (ok (signals (setf *sink* (bridge:js-call "nope" :null :bridge b)) 'bridge:js-function-missing))
    (handler-case (setf *sink* (bridge:js-call "nope" :null :bridge b))
      (bridge:js-function-missing (c)
        (ok (typep c 'bridge:js-call-error))
        (ok (equal "nope" (bridge:js-call-error-function c)))
        (ok (equal "FunctionMissing" (bridge:js-call-error-name c)))))
    (testing "from the wire: the error name FunctionMissing"
      (let ((s (make-instance 'scripted-bridge
                              :reply (lambda (n p)
                                       (declare (ignore n p))
                                       "{\"ok\":false,\"error\":{\"name\":\"FunctionMissing\",\"message\":\"no function x\"}}"))))
        (ok (signals (setf *sink* (bridge:js-call "x" :null :bridge s)) 'bridge:js-function-missing)))
      (let ((s (make-instance 'scripted-bridge
                              :reply (lambda (n p)
                                       (declare (ignore n p))
                                       "{\"ok\":false,\"error\":{\"name\":\"TypeError\",\"message\":\"x is not a function\"}}"))))
        (handler-case (setf *sink* (bridge:js-call "x" :null :bridge s))
          (bridge:js-call-error (c)
            (ng (typep c 'bridge:js-function-missing))
            (ok (equal "TypeError" (bridge:js-call-error-name c)))
            (ok (equal "x is not a function" (bridge:js-call-error-message c)))))))))

(deftest use-value-and-retry-recover-a-failed-call
  (let ((b (bridge:make-loopback-bridge))
        (attempts 0))
    (bridge:loopback-register b "flaky"
                              (lambda (args)
                                (declare (ignore args))
                                (if (< (incf attempts) 3) (error "not yet") "done")))
    (testing "use-value returns the value from js-call"
      (let ((value (handler-bind ((bridge:js-call-error (lambda (c) (use-value 42 c))))
                     (bridge:js-call "flaky" :null :bridge b))))
        (ok (eql 42 value))
        (ok (= 1 attempts))))
    (testing "retry calls again"
      (let ((value (handler-bind ((bridge:js-call-error
                                    (lambda (c) (invoke-restart (find-restart 'bridge:retry c)))))
                     (bridge:js-call "flaky" :null :bridge b))))
        (ok (equal "done" value))
        (ok (= 3 attempts))))))

(deftest an-answer-that-is-not-an-envelope
  (dolist (text '("not json" "[1,2]" "{\"value\":1}" ""))
    (let ((s (make-instance 'scripted-bridge :reply (lambda (n p) (declare (ignore n p)) text))))
      (ok (signals (setf *sink* (bridge:js-call "x" :null :bridge s)) 'bridge:bad-answer)
          (format nil "~s" text))
      (handler-case (setf *sink* (bridge:js-call "x" :null :bridge s))
        (bridge:bad-answer (c)
          (ok (typep c 'bridge:js-bridge-error))
          (ok (equal text (bridge:bad-answer-text c))))))))

(deftest no-bridge
  (let ((bridge:*js-bridge* nil))
    (ok (signals (setf *sink* (bridge:js-call "x" :null)) 'bridge:no-js-bridge))
    (testing "use-value takes a bridge"
      (let ((b (bridge:make-loopback-bridge)))
        (bridge:loopback-register b "x" (lambda (args) (declare (ignore args)) "here"))
        (let ((value (handler-bind ((bridge:no-js-bridge (lambda (c) (use-value b c))))
                       (bridge:js-call "x" :null))))
          (ok (equal "here" value)))))))
