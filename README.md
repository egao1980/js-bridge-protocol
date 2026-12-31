# js-bridge-protocol

Calls between a Common Lisp image and the JavaScript host it runs in: a web worker that holds the image in WebAssembly.

The protocol knows no VM and no browser API. A VM glue subclasses `js-bridge` and gives `bridge-call` one method: two strings in, a string out. A bridge in plain Lisp, the loopback bridge, is included, so code that uses the protocol can be tested on any Lisp with no browser.

The contract, with every function, condition and restart: [cl-stack `docs/capabilities/js-bridge.md`](https://github.com/egao1980/cl-stack/blob/main/docs/capabilities/js-bridge.md).

## Example

```lisp
(asdf:load-system "js-bridge-protocol")
(use-package :js-bridge-protocol)

(defvar *host* (make-loopback-bridge))

;; the "JavaScript" functions
(loopback-register *host* "math.add" (lambda (args) (reduce #'+ args)))
(loopback-register *host* "timer.set" (lambda (ms emit) (funcall emit ms)) :async t)

;; Lisp to JavaScript
(with-js-bridge (*host*)
  (js-call "math.add" #(1 2 3))                    ; => 6
  (js-call-async "timer.set" 250 (lambda (ms) (print ms)))
  (loopback-pump *host*))                          ; prints 250, => 1

;; the host to Lisp
(define-operation "text.length" (args)
  (length (gethash "text" args)))

(handle-message "{\"kind\":\"call\",\"id\":1,\"op\":\"text.length\",\"args\":{\"text\":\"hello\"}}"
                :bridge *host*)
;; => "{\"id\":1,\"ok\":true,\"value\":5}"
```

A failed `js-call` signals `js-call-error` (or `js-function-missing`) with the restarts `retry` and `use-value`. `handle-message` never signals an `error`: `*operation-error-hook*` sees it before unwinding, and the answer is a failure. The hook may answer the message with `(use-value value condition)`; when the error comes from a `js-call` inside the operation, the restart of that call is nearer and takes the value.

## Wire envelopes

All texts are JSON, through [`json-protocol`](https://github.com/egao1980/json-protocol).

Lisp to JavaScript, the payload of `bridge-call` and its answer:

```text
{"fn": NAME, "args": V}                 a call; the answer has its value
{"fn": NAME, "args": V, "id": N}        a call whose results come later, as messages

{"ok": true, "value": V}                a missing value is null
{"ok": false, "error": {"name": N, "message": M}}
```

The error name `FunctionMissing` means there is no such function. The host also has `bridge.functions` (the array of its function names) and `bridge.cancel` (args `{"id": N}`).

The host to Lisp, the argument of `handle-message` and its answer:

```text
{"kind": "call", "id": X, "op": NAME, "args": V}
{"kind": "result", "id": N, "ok": true, "value": V, "more": B}      "more": true keeps the call open
{"kind": "result", "id": N, "ok": false, "error": {"name": N, "message": M}}

{"id": X, "ok": true, "value": R}       a call
{"ok": true}                            a result
{"ok": true, "stale": true}             a result nobody waits for
{"id": X, "ok": false, "error": {"name": TYPE, "message": REPORT}}
```

## Tests

```sh
cl-repo test
```

## License

MIT
