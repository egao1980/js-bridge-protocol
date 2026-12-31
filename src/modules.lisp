(in-package #:js-bridge-protocol)

;;; The JavaScript halves of Lisp systems.

(defclass js-module ()
  ((name :initarg :name)
   (pathname :initarg :pathname)
   (provides :initarg :provides))
  (:documentation "A JavaScript file a Lisp system needs, and the names of the
functions it registers."))

(defun js-module-name (module)
  "The name of MODULE, a string."
  (slot-value module 'name))

(defun js-module-pathname (module)
  "The pathname of the JavaScript file of MODULE, or NIL."
  (slot-value module 'pathname))

(defun js-module-provides (module)
  "The names of the JavaScript functions MODULE registers."
  (slot-value module 'provides))

(defmethod print-object ((module js-module) stream)
  (print-unreadable-object (module stream :type t)
    (prin1 (js-module-name module) stream)))

(defvar *js-modules* (make-hash-table :test 'equal)
  "Name -> JS-MODULE.")

(defun register-js-module (name &key pathname provides)
  "Record that the JavaScript file PATHNAME registers the functions PROVIDES, a
list of names. Replaces a module of the same NAME, a string. Return the
JS-MODULE."
  (check-type name string)
  (setf (gethash name *js-modules*)
        (make-instance 'js-module
                       :name name
                       :pathname (and pathname (pathname pathname))
                       :provides (copy-list provides))))

(defun find-js-module (name)
  "The JS-MODULE named NAME, or NIL."
  (values (gethash name *js-modules*)))

(defun js-modules ()
  "A fresh list of the registered modules, sorted by name."
  (sort (loop for module being the hash-values of *js-modules* collect module)
        #'string< :key #'js-module-name))

(defun missing-js-functions (&key (bridge *js-bridge*))
  "The names the registered modules provide and the JavaScript side of BRIDGE
does not have, sorted."
  (let ((present (js-functions :bridge bridge))
        (missing '()))
    (dolist (module (js-modules) (sort missing #'string<))
      (dolist (name (js-module-provides module))
        (unless (member name present :test #'string=)
          (pushnew name missing :test #'string=))))))
