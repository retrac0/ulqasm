; harness.lisp -- test helpers for the typed Lisp interpreter.
; Loaded first by run-tests.sh (before prelude.lisp and tests.lisp).

; Structural equality for lists (eq is identity only).
(define equal? (lambda (a b)
  (cond ((eq a b) #t)
        ((pair? a) (cond ((pair? b)
                          (cond ((equal? (car a) (car b))
                                 (equal? (cdr a) (cdr b)))
                                (else #f)))
                        (else #f)))
        ((and (number? a) (number? b)) (= a b))
        (else #f))))

(define assert (lambda (label got exp)
  (cond ((equal? got exp) (cons (quote ok) (cons label nil)))
        (else (cons (quote fail) (cons label (cons got (cons exp nil))))))))

; Section markers for debugging (printed as (section NAME)).
(define test-begin (lambda (name)
  (cons (quote section) (cons name nil))))

(define test-end (lambda (name)
  (cons (quote section-end) (cons name nil))))
