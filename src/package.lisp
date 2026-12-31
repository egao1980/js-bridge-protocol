(defpackage #:js-bridge-protocol
  (:nicknames #:stack-js-bridge)
  (:use #:cl)
  (:export
   ;; the bridge and the one primitive a VM glue supplies
   #:js-bridge
   #:*js-bridge*
   #:with-js-bridge
   #:bridge-call
   #:bridge-name
   ;; for a VM glue that moves octets itself
   #:bridge-octets-p
   #:bridge-call-octets
   #:bridge-take-octets
   ;; Lisp to JavaScript
   #:js-call
   #:js-call-async
   #:pending-call
   #:pending-call-id
   #:pending-call-function
   #:pending-calls
   #:cancel-js-call
   #:js-functions
   ;; host to Lisp
   #:handle-message
   #:define-operation
   #:register-operation
   #:find-operation
   #:remove-operation
   #:operation-names
   #:*operation-error-hook*
   ;; JavaScript halves of Lisp systems
   #:register-js-module
   #:js-module
   #:js-modules
   #:find-js-module
   #:js-module-name
   #:js-module-pathname
   #:js-module-provides
   #:missing-js-functions
   ;; conditions and restarts
   #:js-bridge-error
   #:no-js-bridge
   #:js-call-error
   #:js-call-error-function
   #:js-call-error-name
   #:js-call-error-message
   #:js-function-missing
   #:bad-answer
   #:bad-answer-text
   #:bad-message
   #:bad-message-text
   #:unknown-operation
   #:unknown-operation-name
   #:retry
   ;; the loopback bridge
   #:loopback-bridge
   #:make-loopback-bridge
   #:loopback-register
   #:loopback-pump
   #:loopback-calls))
