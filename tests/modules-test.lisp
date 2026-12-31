(in-package #:js-bridge-protocol/tests)

;;; The JavaScript half of a Lisp system: a file and the functions it
;;; registers. A packager stages the files; a start-up check compares the
;;; names with what the JavaScript side really has.

(deftest the-javascript-side-lists-its-functions
  (let ((b (bridge:make-loopback-bridge)))
    (ok (null (bridge:js-functions :bridge b)))
    (bridge:loopback-register b "timer.set" (lambda (args emit) (declare (ignore args emit))) :async t)
    (bridge:loopback-register b "console.log" #'identity)
    (ok (equal '("console.log" "timer.set") (bridge:js-functions :bridge b))
        "sorted; the built-in bridge.* functions are not listed")
    (ok (null (bridge:loopback-calls b)) "calls of bridge.* functions are not recorded")))

(deftest modules
  (let ((file (merge-pathnames "js/t-fetch.js" (uiop:temporary-directory))))
    (let ((module (bridge:register-js-module "t-fetch"
                                             :pathname file
                                             :provides '("t.http.request" "t.http.fetch"))))
      (ok (typep module 'bridge:js-module))
      (ok (equal "t-fetch" (bridge:js-module-name module)))
      (ok (equal (pathname file) (bridge:js-module-pathname module)))
      (ok (equal '("t.http.request" "t.http.fetch") (bridge:js-module-provides module)))
      (ok (eq module (bridge:find-js-module "t-fetch")))
      (ok (member module (bridge:js-modules)))
      (ok (null (bridge:find-js-module "t-none"))))
    (testing "registering again replaces"
      (let ((module (bridge:register-js-module "t-fetch" :pathname file :provides '("t.http.request"))))
        (ok (eq module (bridge:find-js-module "t-fetch")))
        (ok (= 1 (count "t-fetch" (bridge:js-modules) :key #'bridge:js-module-name :test #'equal)))))
    (testing "what the modules need and the JavaScript side lacks"
      (let ((b (bridge:make-loopback-bridge)))
        (ok (member "t.http.request" (bridge:missing-js-functions :bridge b) :test #'equal))
        (bridge:loopback-register b "t.http.request" #'identity)
        (ng (member "t.http.request" (bridge:missing-js-functions :bridge b) :test #'equal))))))
