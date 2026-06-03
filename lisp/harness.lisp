; harness.lisp -- test helpers for the typed Lisp interpreter.
; Loaded first by run-tests.sh, before prelude.lisp and the tests/*.lisp suites.
;
; Each `assert` prints (ok LABEL) or (fail LABEL GOT EXP) and bumps a counter.
; The final suite (tests/zz_results.lisp) prints (results PASS FAIL) and yields
; FAIL as the program's last value, so run-tests.sh / the Haskell harness can
; gate on "last line is 0 and no (fail ...) lines".

; Structural equality for lists (eq? is identity only).
(define equal? (lambda (a b)
  (cond ((eq? a b) true)
        ((pair? a) (cond ((pair? b)
                          (cond ((equal? (car a) (car b))
                                 (equal? (cdr a) (cdr b)))
                                (else nil)))
                        (else nil)))
        ((and (number? a) (number? b)) (= a b))
        (else nil))))

(define pass-count 0)
(define fail-count 0)

(define assert (lambda (label got exp)
  (if (equal? got exp)
    (begin (set! pass-count (+ pass-count 1))
           (cons (quote ok) (cons label nil)))
    (begin (set! fail-count (+ fail-count 1))
           (cons (quote fail) (cons label (cons got (cons exp nil))))))))

(define results (lambda ()
  (cons (quote results) (cons pass-count (cons fail-count nil)))))

; Section markers for readability (printed as (section NAME)).
(define test-begin (lambda (name)
  (cons (quote section) (cons name nil))))

(define test-end (lambda (name)
  (cons (quote section-end) (cons name nil))))
