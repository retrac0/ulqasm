; tests/tail.lisp -- proper-tail-call regression suite.
;
; Every assertion here drives a loop deep enough to exhaust the control stack
; under a non-tail evaluator. They pass only because tail positions reuse the
; current eval frame (see Architecture.md). N is kept modest so the suite stays
; within the Haskell harness's cycle budget; the dedicated Main.hs case pushes a
; single loop to 1,000,000 for the dramatic version.

(test-begin 'tail-recursion)

; self tail recursion through `if`
(define (count-down n) (if (fx= n 0) 'done (count-down (fx- n 1))))
(assert 'tail-if (count-down 20000) 'done)

; accumulator through a `cond` else clause
(define (sum-to n acc) (cond ((fx= n 0) acc) (else (sum-to (fx- n 1) (fx+ acc 1)))))
(assert 'tail-cond (sum-to 20000 0) 20000)

; named-let loop
(assert 'tail-named-let
  (let loop ((n 20000)) (if (fx= n 0) 'ok (loop (fx- n 1))))
  'ok)

; mutual recursion through letrec bindings
(assert 'tail-letrec-mutual
  (letrec ((ev? (lambda (n) (if (fx= n 0) true (od? (fx- n 1)))))
           (od? (lambda (n) (if (fx= n 0) nil (ev? (fx- n 1))))))
    (ev? 20000))
  true)

; mutual recursion across separate top-level defines (needs genv fallthrough)
(define (top-ev? n) (if (fx= n 0) true (top-od? (fx- n 1))))
(define (top-od? n) (if (fx= n 0) nil (top-ev? (fx- n 1))))
(assert 'tail-top-mutual (top-ev? 20000) true)

; tail position through `and` and `when`
(define (and-loop n) (and true (if (fx= n 0) 'a (and-loop (fx- n 1)))))
(assert 'tail-and (and-loop 20000) 'a)
(define (when-loop n) (when true (if (fx= n 0) 'w (when-loop (fx- n 1)))))
(assert 'tail-when (when-loop 20000) 'w)

(test-end 'tail-recursion)
