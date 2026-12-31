;;; Calls between a Lisp image and the JavaScript host it runs in (a web
;;; worker): one synchronous primitive the VM glue supplies, and on top of it
;;; JSON calls, results that arrive as later messages, and the entry the host
;;; calls for each message. No backend for a VM is in here; the loopback
;;; bridge (plain Lisp) is, for tests and for development on any Lisp.
(defsystem "js-bridge-protocol"
  :version "0.2.0"
  :description "Calls between a Lisp image and its JavaScript host (web worker): synchronous calls, results as later messages, octet vectors beside the JSON value, the message entry, a loopback bridge for tests"
  :author "Nikolai Matiushev"
  :license "MIT"
  :depends-on ((:version "json-protocol" "0.22.0")
               ;; base64: octets on a bridge that carries only text
               (:version "encoding-protocol" "0.26.1"))
  :serial t
  :pathname "src"
  :components ((:file "package")
               (:file "protocol")
               (:file "conditions")
               (:file "wire")
               (:file "calls")
               (:file "messages")
               (:file "modules")
               (:file "loopback"))
  :in-order-to ((test-op (test-op "js-bridge-protocol/tests"))))

(defsystem "js-bridge-protocol/tests"
  :depends-on ("js-bridge-protocol"
               (:version "json-backend-jzon" "0.13.3")
               (:version "rove" "0.16.4"))
  :pathname "tests"
  :serial t
  :components ((:file "package")
               (:file "calls-test")
               (:file "async-test")
               (:file "octets-test")
               (:file "messages-test")
               (:file "modules-test"))
  :perform (test-op (o c)
                    (unless (symbol-call :rove :run c)
                      (error "tests failed for ~A" (component-name c)))))
