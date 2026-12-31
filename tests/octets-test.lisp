(in-package #:js-bridge-protocol/tests)

;;; Octet vectors beside the JSON value. The same calls run on a bridge that moves octets
;;; itself and on one that cannot, where they travel as base64 in the JSON text.

(defun octets (&rest values)
  (coerce values '(simple-array (unsigned-byte 8) (*))))

(defun many-octets (length)
  (let ((octets (make-array length :element-type '(unsigned-byte 8))))
    (dotimes (i length octets)
      (setf (aref octets i) (mod (* 7 i) 256)))))

(defun octet-vector-p (value)
  (typep value '(simple-array (unsigned-byte 8) (*))))

(defun echo-bridge (native)
  "A loopback bridge whose \"echo\" and \"echo.later\" give back what they get."
  (let ((b (bridge:make-loopback-bridge :octets native)))
    (bridge:loopback-register b "echo" (lambda (args &optional octets) (values args octets)))
    (bridge:loopback-register b "echo.later"
                              (lambda (args emit &optional octets)
                                (funcall emit args :octets octets))
                              :async t)
    b))

(deftest which-bridges-move-octets
  (ok (bridge:bridge-octets-p (bridge:make-loopback-bridge)))
  (ng (bridge:bridge-octets-p (bridge:make-loopback-bridge :octets nil)))
  (ng (bridge:bridge-octets-p (make-instance 'scripted-bridge))
      "a bridge with no methods for it does not"))

(deftest-parametrize octets-go-both-ways
    ((native) :ids ("native" "base64")
     (t)
     (nil))
  (let ((b (echo-bridge native)))
    (dolist (sent (list (list (octets 0 127 128 255))
                        (list (octets))
                        (list (octets 1))
                        (list (octets 1 2) (octets) (octets 3))
                        (list (many-octets 100000))))
      (multiple-value-bind (value got) (bridge:js-call "echo" (obj "k" "v") :octets sent :bridge b)
        (ok (equal "v" (field value "k")))
        (ok (equalp sent got))
        (ok (every #'octet-vector-p got))
        (ok (notany #'eq sent got) "the vectors are copies")))
    (testing "with none there is no second value"
      (ok (equal '(1 nil) (multiple-value-list (bridge:js-call "echo" 1 :bridge b)))))))

(deftest-parametrize octets-of-later-results
    ((native) :ids ("native" "base64")
     (t)
     (nil))
  (let ((b (echo-bridge native))
        (got '()))
    (flet ((collect (&rest arguments) (push arguments got)))
      (bridge:js-call-async "echo.later" 1 #'collect :octets (list (octets 1 2)) :bridge b)
      (bridge:js-call-async "echo" 2 #'collect :octets (list (octets 3) (octets 4)) :bridge b)
      (bridge:js-call-async "echo.later" 3 #'collect :bridge b)
      (ok (= 3 (bridge:loopback-pump b)))
      (ok (equalp (list (list 1 (list (octets 1 2)))
                        (list 2 (list (octets 3) (octets 4)))
                        '(3))
                  (reverse got))
          "the second argument is there only when octets came"))))

(deftest-parametrize a-stream-with-a-vector-in-each-result
    ((native) :ids ("native" "base64")
     (t)
     (nil))
  (let ((b (bridge:make-loopback-bridge :octets native))
        (got '()))
    (bridge:loopback-register b "chunks"
                              (lambda (args emit)
                                (let ((buffer (octets 0)))
                                  (dotimes (i args)
                                    ;; What was emitted does not change with the buffer.
                                    (setf (aref buffer 0) i)
                                    (funcall emit i :octets (list buffer) :more t)))
                                (funcall emit "end"))
                              :async t)
    (bridge:js-call-async "chunks" 3 (lambda (value &optional octets) (push (cons value octets) got))
                          :bridge b)
    (bridge:loopback-pump b)
    (ok (equalp (list (list 0 (octets 0)) (list 1 (octets 1)) (list 2 (octets 2)) (list "end"))
                (reverse got)))
    (ok (null (bridge:pending-calls :bridge b)))))

(deftest what-octets-may-be
  (let ((b (echo-bridge t)))
    (flet ((echo (octets)
             (first (nth-value 1 (bridge:js-call "echo" 1 :octets (list octets) :bridge b)))))
      (testing "any vector of octets, also one that is not simple"
        (let ((v (make-array 4 :element-type '(unsigned-byte 8) :fill-pointer 2 :initial-element 9)))
          (ok (equalp (octets 9 9) (echo v)))
          (ok (equalp (octets 9)
                      (echo (make-array 1 :element-type '(unsigned-byte 8)
                                          :displaced-to v :displaced-index-offset 1))))))
      (testing "nothing else, and then nothing is called"
        (ok (signals (echo "text") 'type-error))
        (ok (signals (echo nil) 'type-error))
        (ok (signals (bridge:js-call "echo" 1 :octets (octets 1) :bridge b) 'type-error)
            "a vector where a list of vectors belongs")
        (ok (= 2 (length (bridge:loopback-calls b))))))))

(deftest-parametrize a-failed-call-with-octets
    ((native) :ids ("native" "base64")
     (t)
     (nil))
  (let ((b (bridge:make-loopback-bridge :octets native))
        (seen '()))
    (bridge:loopback-register b "save" (lambda (args octets)
                                         (declare (ignore args))
                                         (push (first octets) seen)
                                         (if (rest seen) (values "saved" octets) (error "busy"))))
    (ok (signals (bridge:js-call "absent" 1 :octets (list (octets 1)) :bridge b)
                 'bridge:js-function-missing))
    (multiple-value-bind (value got)
        (handler-bind ((bridge:js-call-error #'bridge:retry))
          (bridge:js-call "save" 1 :octets (list (octets 5 6)) :bridge b))
      (ok (equal "saved" value))
      (ok (equalp (list (octets 5 6)) got))
      (ok (equalp (list (octets 5 6) (octets 5 6)) seen) "retry sends them again"))))

(deftest the-wire-of-a-bridge-that-cannot
  (let ((b (make-instance 'scripted-bridge
                          :reply (lambda (name payload)
                                   (declare (ignore name payload))
                                   "{\"ok\":true,\"value\":7,\"octets\":[\"AQL/\",\"\"]}"))))
    (multiple-value-bind (value got) (bridge:js-call "f" 1 :octets (list (octets 255) (octets)) :bridge b)
      (ok (= 7 value))
      (ok (equalp (list (octets 1 2 255) (octets)) got)))
    (ok (equalp #("/w==" "") (field (json:decode (cdr (first (scripted-seen b)))) "octets")))
    (bridge:js-call "f" 1 :bridge b)
    (ok (null (nth-value 1 (gethash "octets" (json:decode (cdr (first (scripted-seen b)))))))
        "without octets the request is what it was")
    (testing "octets that are none"
      (dolist (bad '("[\"!\"]" "[1]" "3" "{\"parcel\":1}" "{\"parcel\":1,\"lengths\":[-1]}"))
        (setf (scripted-reply b)
              (lambda (n p) (declare (ignore n p)) (format nil "{\"ok\":true,\"octets\":~a}" bad)))
        (ok (signals (bridge:js-call "f" 1 :bridge b) 'bridge:bad-answer) bad)))))

;;; What a bridge that moves octets sees.

(defclass native-bridge (scripted-bridge)
  ((parcels :initform '() :accessor native-parcels :documentation "(id . vectors)")
   (taken :initform '() :accessor native-taken :documentation "(id . number of vectors), newest first")
   (sent :initform '() :accessor native-sent)))

(defmethod bridge:bridge-octets-p ((bridge native-bridge)) t)

(defmethod bridge:bridge-call-octets ((bridge native-bridge) name payload octets)
  (push octets (native-sent bridge))
  (bridge:bridge-call bridge name payload))

(defmethod bridge:bridge-take-octets ((bridge native-bridge) parcel vectors)
  (push (cons parcel (length vectors)) (native-taken bridge))
  (when vectors
    (let ((source (or (cdr (assoc parcel (native-parcels bridge)))
                      (error "no parcel ~a" parcel))))
      (mapc #'replace vectors source))))

(defun parcel-reply (answer)
  (lambda (name payload) (declare (ignore name payload)) answer))

(deftest the-generic-functions-of-a-bridge-that-can
  (let ((b (make-instance 'native-bridge
                          :reply (parcel-reply "{\"ok\":true,\"value\":7,\"octets\":{\"parcel\":3,\"lengths\":[2,0]}}"))))
    (setf (native-parcels b) (list (list 3 (octets 8 9) (octets))))
    (let ((sent (octets 1 2)))
      (multiple-value-bind (value got) (bridge:js-call "f" 1 :octets (list sent) :bridge b)
        (ok (= 7 value))
        (ok (equalp (list (octets 8 9) (octets)) got)))
      (ok (eq sent (first (first (native-sent b)))) "a simple vector is not copied before"))
    (ok (null (nth-value 1 (gethash "octets" (json:decode (cdr (first (scripted-seen b))))))))
    (ok (equal '((3 . 2)) (native-taken b)))
    (testing "a call without octets is a BRIDGE-CALL, and its result can have some"
      (bridge:js-call "f" 1 :bridge b)
      (ok (= 1 (length (native-sent b)))))
    (testing "when they cannot be taken, the bridge is told to forget them"
      (setf (native-parcels b) '()
            (native-taken b) '())
      (ok (signals (bridge:js-call "f" 1 :bridge b) 'error))
      (ok (equal '((3 . 0) (3 . 2)) (native-taken b))))))

(deftest-parametrize octets-of-a-canceled-call
    ((native) :ids ("native" "base64")
     (t)
     (nil))
  (let* ((b (echo-bridge native))
         (got '())
         (pending (bridge:js-call-async "echo.later" 1 (lambda (&rest all) (push all got))
                                        :octets (list (octets 1)) :bridge b)))
    (bridge:cancel-js-call pending :bridge b)
    (ok (= 0 (bridge:loopback-pump b)))
    (ok (null got))))
