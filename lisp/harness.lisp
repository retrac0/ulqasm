; harness.lisp -- test helpers for the typed Lisp interpreter.
; Loaded first by run-tests.sh, before prelude.lisp and the tests/*.lisp suites.
;
; Each `assert` prints (ok LABEL) or (fail LABEL GOT EXP) and bumps a counter.
; The final suite (tests/zz_results.lisp) prints (results PASS FAIL) and yields
; FAIL as the program's last value, so run-tests.sh / the Haskell harness can
; gate on "last line is 0 and no (fail ...) lines".

; Structural equality for lists (eq? is identity only).  Uses the fixnum-base
; primitives (fixnum? / fx=) so it works in the prelude-less core suite too;
; bignums, being conses, are compared by the structural pair branch above.  (The
; prelude redefines equal? with the type-generic = for the full suite.)
(define equal? (lambda (a b)
  (cond ((eq? a b) true)
        ((pair? a) (cond ((pair? b)
                          (cond ((equal? (car a) (car b))
                                 (equal? (cdr a) (cdr b)))
                                (else nil)))
                        (else nil)))
        ((and (fixnum? a) (fixnum? b)) (fx= a b))
        (else nil))))

(define pass-count 0)
(define fail-count 0)

(define assert (lambda (label got exp)
  (if (equal? got exp)
    (begin (set! pass-count (fx+ pass-count 1))
           (cons (quote ok) (cons label nil)))
    (begin (set! fail-count (fx+ fail-count 1))
           (cons (quote fail) (cons label (cons got (cons exp nil))))))))

(define results (lambda ()
  (cons (quote results) (cons pass-count (cons fail-count nil)))))

; Section markers for readability (printed as (section NAME)).
(define test-begin (lambda (name)
  (cons (quote section) (cons name nil))))

(define test-end (lambda (name)
  (cons (quote section-end) (cons name nil))))
