(in-package #:js-bridge-protocol/tests)

;;; Lisp to JavaScript with the result as later messages: JS-CALL-ASYNC.
;;; The loopback bridge queues what its asynchronous functions emit;
;;; LOOPBACK-PUMP delivers the queue through HANDLE-MESSAGE, as the worker's
;;; own loop delivers a fired timer or a finished fetch.

(defun timer-bridge ()
  "A loopback bridge with timer.set: emits its ms once."
  (let ((b (bridge:make-loopback-bridge)))
    (bridge:loopback-register b "timer.set"
                              (lambda (args emit) (funcall emit (field args "ms")))
                              :async t)
    b))

(deftest the-result-arrives-as-a-later-message
  (let ((b (timer-bridge))
        (got '()))
    (let ((pending (bridge:js-call-async "timer.set" (obj "ms" 10)
                                         (lambda (value) (push value got))
                                         :bridge b)))
      (ok (typep pending 'bridge:pending-call))
      (ok (typep (bridge:pending-call-id pending) '(integer 1)))
      (ok (equal "timer.set" (bridge:pending-call-function pending)))
      (ok (null got) "nothing ran during the call")
      (ok (equal (list pending) (bridge:pending-calls :bridge b)))
      (ok (= 1 (bridge:loopback-pump b)))
      (ok (equal '(10) got))
      (ok (null (bridge:pending-calls :bridge b)))
      (ok (= 0 (bridge:loopback-pump b))))))

(deftest each-call-has-its-own-id
  (let* ((b (timer-bridge))
         (got '())
         (p1 (bridge:js-call-async "timer.set" (obj "ms" 1) (lambda (v) (push (list :a v) got)) :bridge b))
         (p2 (bridge:js-call-async "timer.set" (obj "ms" 2) (lambda (v) (push (list :b v) got)) :bridge b)))
    (ok (/= (bridge:pending-call-id p1) (bridge:pending-call-id p2)))
    (ok (= 2 (bridge:loopback-pump b)))
    (ok (equal '((:a 1) (:b 2)) (reverse got)) "delivered oldest first")))

(deftest the-asynchronous-request-carries-the-id
  (let* ((s (make-instance 'scripted-bridge
                           :reply (lambda (n p) (declare (ignore n p)) "{\"ok\":true}")))
         (pending (bridge:js-call-async "http.fetch" (obj "url" "/x") #'identity :bridge s))
         (request (json:decode (cdr (first (scripted-seen s))))))
    (ok (equal "http.fetch" (field request "fn")))
    (ok (eql (bridge:pending-call-id pending) (field request "id")))
    (ok (equal "/x" (field (field request "args") "url")))))

(deftest a-stream-of-results-keeps-the-call-pending
  (let ((b (bridge:make-loopback-bridge))
        (got '()))
    (bridge:loopback-register b "http.fetch"
                              (lambda (args emit)
                                (declare (ignore args))
                                (funcall emit "chunk-1" :more t)
                                (funcall emit "chunk-2" :more t)
                                (funcall emit "end"))
                              :async t)
    (bridge:js-call-async "http.fetch" :null (lambda (v) (push v got)) :bridge b)
    (ok (= 1 (bridge:loopback-pump b :limit 1)))
    (ok (equal '("chunk-1") got))
    (ok (= 1 (length (bridge:pending-calls :bridge b))) "still pending after a chunk")
    (ok (= 2 (bridge:loopback-pump b)))
    (ok (equal '("chunk-1" "chunk-2" "end") (reverse got)))
    (ok (null (bridge:pending-calls :bridge b)))))

(deftest emit-may-happen-long-after-the-call
  (let ((b (bridge:make-loopback-bridge))
        (emit nil)
        (got '()))
    (bridge:loopback-register b "later"
                              (lambda (args e) (declare (ignore args)) (setf emit e))
                              :async t)
    (bridge:js-call-async "later" :null (lambda (v) (push v got)) :bridge b)
    (ok (= 0 (bridge:loopback-pump b)))
    (funcall emit "now")
    (ok (= 1 (bridge:loopback-pump b)))
    (ok (equal '("now") got))))

(deftest a-failed-result-goes-to-the-error-callback
  (let ((b (bridge:make-loopback-bridge))
        (got '())
        (failed '()))
    (bridge:loopback-register b "http.fetch"
                              (lambda (args emit)
                                (declare (ignore args))
                                (funcall emit nil :error "network down"))
                              :async t)
    (bridge:js-call-async "http.fetch" :null
                          (lambda (v) (push v got))
                          :error-callback (lambda (c) (push c failed))
                          :bridge b)
    (ok (= 1 (bridge:loopback-pump b)))
    (ok (null got))
    (ok (= 1 (length failed)))
    (let ((c (first failed)))
      (ok (typep c 'bridge:js-call-error))
      (ok (equal "http.fetch" (bridge:js-call-error-function c)))
      (ok (equal "Error" (bridge:js-call-error-name c)))
      (ok (equal "network down" (bridge:js-call-error-message c))))
    (ok (null (bridge:pending-calls :bridge b)))))

(deftest a-call-that-cannot-start-leaves-nothing-pending
  (let ((b (bridge:make-loopback-bridge)))
    (ok (signals (setf *sink* (bridge:js-call-async "nope" :null #'identity :bridge b))
            'bridge:js-function-missing))
    (ok (null (bridge:pending-calls :bridge b)))))

(deftest cancel
  (let ((b (timer-bridge))
        (got '()))
    (let ((pending (bridge:js-call-async "timer.set" (obj "ms" 5) (lambda (v) (push v got)) :bridge b)))
      (ok (eq t (bridge:cancel-js-call pending :bridge b)))
      (ok (null (bridge:pending-calls :bridge b)))
      (ok (= 0 (bridge:loopback-pump b)) "the loopback drops what a canceled call emitted")
      (ok (null got))
      (ok (null (bridge:cancel-js-call pending :bridge b)) "a second cancel does nothing"))
    (testing "canceling after the result does nothing"
      (let ((pending (bridge:js-call-async "timer.set" (obj "ms" 6) (lambda (v) (push v got)) :bridge b)))
        (bridge:loopback-pump b)
        (ok (equal '(6) got))
        (ok (null (bridge:cancel-js-call pending :bridge b)))))))

(deftest a-result-nobody-waits-for-is-dropped
  (let* ((b (bridge:make-loopback-bridge))
         (reply (answer (bridge:handle-message
                         (message "kind" "result" "id" 987654 "ok" t "value" 1)
                         :bridge b))))
    (ok (eq t (field reply "ok")))
    (ok (eq t (field reply "stale")))))
