; edge_cases.lisp -- probes for fragile inputs in the typed Lisp interpreter.
;
; Run with the debug build for expression context and stack depths on errors:
;     make -C lisp edge-cases
;
; Each probe is labeled; expected outcomes are noted in comments. The session
; should survive every handled error and halt cleanly at EOF.

(define begin (lambda (a b) b))

; --- Handled runtime errors (raise -> REPL, no result printed) ----------------

; Type error: non-fixnum to + 
(+ 1 (quote a))

; Type error: / on non-numbers
(/ (quote x) 2)

; Division by zero
(/ 1 0)

; Apply non-function
(define n 1)
(n 2)

; Apply non-lambda (number)
(42 1)

; Apply non-lambda (symbol)
((quote car) '(a))

; --- Silent mis-features (no error; may surprise users) -----------------------

; car/cdr on atoms return nil rather than erroring
(car 5)
(cdr (quote hello))

; Unbound symbol self-evaluates
(quote never-defined)

; Wrong arity: extra args to a unary lambda are ignored by pairlis tail
((lambda (x) x) 1 2 3)

; Wrong arity: too few args leaves params unbound (lookup falls through)
((lambda (x y) (cons x y)) 1)

; --- Reader / input edge cases ------------------------------------------------

; Unclosed list at EOF
(begin (quote (a b c))

; Unexpected close paren (consumed; REPL continues)
)

; --- Stress (stack overflow is caught instead of silent corruption) -----------
; Deep recursion: (d 25000) completes with 128K-word stacks.
; (build N) with large N may hit ERR: stack overflow during print_obj recursion.

;(define d (lambda (n) (cond ((= n 0) 0) (t (d (- n 1))))))
;(d 25000)

;(define build (lambda (n) (cond ((= n 0) nil) (t (cons n (build (- n 1)))))))
;(build 20000)

; Token length: namebuf holds 39 chars safely; the 40th overwrites adjacent
; cells (gp, ...) and breaks intern/print.
;(quote xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx)

done
