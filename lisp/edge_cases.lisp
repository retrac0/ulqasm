; edge_cases.lisp -- probes for fragile inputs in the typed Lisp interpreter.
;
; Run with the debug build for expression context on errors:
;     make -C lisp edge-cases
;
; Each probe is labeled; expected outcomes are noted in comments. The session
; should survive every handled error and halt cleanly at EOF.

; --- Handled runtime errors (raise -> REPL, no result printed) ----------------

; Type error: non-fixnum to +
(fx+ 1 (quote a))

; Type error: / on non-numbers
(fx/ (quote x) 2)

; Division by zero
(fx/ 1 0)

; Apply non-function
(define n 1)
(n 2)

; Apply non-lambda (number)
(42 1)

; Unbound variable
never-defined

; car/cdr on non-pair
(car 5)
(cdr (quote hello))

; Arity mismatch
((lambda (x) x) 1 2 3)
((lambda (x y) (cons x y)) 1)

; --- Reader errors (raise -> REPL, session continues) -----------------------

; Unclosed list at EOF
(begin (quote (a b c)))

; Unexpected close paren on its own line (error, then REPL continues)
)

; Session should still accept a final form:
(fx+ 1 2)

done
