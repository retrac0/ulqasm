; tests/control.lisp -- conditionals, binding, sequencing, and the
; dynamic-extent forms (fluid-let / guard / reset-shift).

(test-begin 'control-derived)

(assert 'cond-first (cond ((pair? 'x) 'no) (else 'yes)) 'yes)
(assert 'cond-bodyless (cond (42) (else 'no)) 42)
(assert 'if-true (if true 1 2) 1)
(assert 'if-false (if nil 1 2) 2)
(assert 'if-no-alt (if nil 1) nil)
(assert 'begin-seq (begin 10 20 30) 30)
(assert 'and-true (and (fx= 2 2) (fx> 2 1)) true)
(assert 'and-false (and (fx= 2 2) (fx< 2 1)) nil)
(assert 'and-empty (and) true)
(assert 'and-first-short (and nil 'unreached) nil)
(assert 'or-true (or nil (fx= 2 2)) true)
(assert 'or-false (or nil nil) nil)
(assert 'or-empty (or) nil)
(assert 'or-first (or 'first 'unreached) 'first)
(assert 'let-simple (let ((x 2) (y 3)) (fx* x y)) 6)
(assert 'letstar (let ((x 2) (y 3)) (let* ((x 7) (z (fx+ x y))) (fx* z x))) 70)
(assert 'letrec-even
  (letrec ((even? (lambda (n) (if (fx= n 0) true (odd? (fx- n 1)))))
           (odd?  (lambda (n) (if (fx= n 0) nil (even? (fx- n 1))))))
    (even? 88))
  true)
(assert 'case-match (case (fx* 2 3) ((2 3 5 7) 'prime) ((1 4 6) 'composite)) 'composite)
(assert 'case-else (case 'z ((a) 'vowel) (else 'other)) 'other)

(define counter 0)
(assert 'setbang (begin (set! counter (fx+ counter 1)) counter) 1)

(test-end 'control-derived)

(test-begin 'control-binding-user-call)

; Regression: a binding form whose init calls a user-defined function must not
; drop sibling bindings. Evaluating a user call runs the evaluator, which reuses
; elst / pks / pvs / fn (and ask) as scratch -- so each binding helper must spill
; its loop-carried state across the init eval. Single-binding forms always
; worked (the scratch happens to be nil afterward); the bug bit >= 2 bindings in
; let / let* / letrec / named let / fluid-let.
(define (uc-id x) x)
(define uc-base 5)

(assert 'let-user-call-first  (let ((a (uc-id 1)) (b 2)) (list a b)) '(1 2))
(assert 'let-user-call-second (let ((a 1) (b (uc-id 2))) (list a b)) '(1 2))
(assert 'let-user-call-all
  (let ((a (uc-id 1)) (b (uc-id 2)) (c (uc-id 3))) (list a b c)) '(1 2 3))
(assert 'letstar-user-call
  (let* ((a (uc-id 1)) (b (fx+ a 2)) (c (uc-id (fx* b 10)))) (list a b c)) '(1 3 30))
(assert 'letrec-user-call (letrec ((a (uc-id 1)) (b (uc-id 2))) (list a b)) '(1 2))
; A letrec value init that merely references another variable also clobbered the
; name register (the binding has to be written under the saved name).
(assert 'letrec-value-ref (letrec ((a (fx+ uc-base 1)) (b 9)) (list a b)) '(6 9))
(assert 'named-let-user-call-init
  (let loop ((a (uc-id 1)) (b 2)) (list a b)) '(1 2))
(assert 'fluid-let-user-call
  (fluid-let ((fl-p (uc-id 1)) (fl-q 2)) (list fl-p fl-q)) '(1 2))

(test-end 'control-binding-user-call)

(test-begin 'control-dynamic)

(assert 'fluid-let-simple (fluid-let ((x 10)) (fx+ x 1)) 11)
(assert 'fluid-let-in-add (fx+ (fluid-let ((x 10)) x) 1) 11)
(assert 'fluid-let-shadow
  (let ((x 1))
    (fluid-let ((x 10)) x))
  10)
(assert 'guard-ok (guard (e (else 99)) (fx+ 2 3)) 5)
(assert 'guard-raise (guard (e (else 99)) (raise 42)) 99)
(assert 'reset-shift
  (reset (fx+ 1 (shift (lambda (k) (k 5)))))
  6)

(test-end 'control-dynamic)
