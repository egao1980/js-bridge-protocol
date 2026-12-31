---
system: js-bridge-protocol
test-system: js-bridge-protocol/tests
brief: ../lane-cl-stack-web-worker-facade-win-b52f/docs/capabilities/js-bridge.md
---

# js-bridge-protocol 0.1.0

Implement the protocol the brief describes, so that `js-bridge-protocol/tests` passes.

- `src/package.lisp` and `src/protocol.lisp` hold the exported names and the shape (the class, the two generic functions, the two variables, two macros). Keep those names and lambda lists. Add files and slots as needed and list them in the `.asd`.
- Everything exported in `src/package.lisp` gets a definition and a docstring. Export nothing else without a reason in `notes.md`.
- Dependencies: `json-protocol` only (it encodes and decodes with no backend loaded). No ASDF or UIOP calls at run time in `src/`: a stripped world has neither.
- No threads, no locks needed: the image runs one message at a time. No reader conditionals: the code is portable Common Lisp (SBCL, CCL, ABCL in CI; Miser and ECL as targets).
- Conditions and restarts as the brief's table says. `handle-message` never lets an `error` escape; other conditions pass.
- README: what it is, a short example with the loopback bridge, the wire envelopes, a link to the brief.
