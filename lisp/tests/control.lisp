; tests/control.lisp -- conditionals, binding, sequencing, and the
; dynamic-extent forms (fluid-let / guard / reset-shift).

(test-begin 'control-derived)

(assert 'cond-first (cond ((pair? 'x) 'no) (else 'yes)) 'yes)
(assert 'cond-bodyless (cond (42) (else 'no)) 42)
(assert 'if-true (if true 1 2) 1)
(assert 'if-false (if nil 1 2) 2)
(assert 'if-no-alt (if nil 1) nil)
(assert 'begin-seq (begin 10 20 30) 30)
(assert 'and-true (and (= 2 2) (> 2 1)) true)
(assert 'and-false (and (= 2 2) (< 2 1)) nil)
(assert 'and-empty (and) true)
(assert 'and-first-short (and nil 'unreached) nil)
(assert 'or-true (or nil (= 2 2)) true)
(assert 'or-false (or nil nil) nil)
(assert 'or-empty (or) nil)
(assert 'or-first (or 'first 'unreached) 'first)
(assert 'let-simple (let ((x 2) (y 3)) (* x y)) 6)
(assert 'letstar (let ((x 2) (y 3)) (let* ((x 7) (z (+ x y))) (* z x))) 70)
(assert 'letrec-even
  (letrec ((even? (lambda (n) (if (= n 0) true (odd? (- n 1)))))
           (odd?  (lambda (n) (if (= n 0) nil (even? (- n 1))))))
    (even? 88))
  true)
(assert 'case-match (case (* 2 3) ((2 3 5 7) 'prime) ((1 4 6) 'composite)) 'composite)
(assert 'case-else (case 'z ((a) 'vowel) (else 'other)) 'other)

(define counter 0)
(assert 'setbang (begin (set! counter (+ counter 1)) counter) 1)

(test-end 'control-derived)

(test-begin 'control-dynamic)

(assert 'fluid-let-simple (fluid-let ((x 10)) (+ x 1)) 11)
(assert 'fluid-let-in-add (+ (fluid-let ((x 10)) x) 1) 11)
(assert 'fluid-let-shadow
  (let ((x 1))
    (fluid-let ((x 10)) x))
  10)
(assert 'guard-ok (guard (e (else 99)) (+ 2 3)) 5)
(assert 'guard-raise (guard (e (else 99)) (raise 42)) 99)
(assert 'reset-shift
  (reset (+ 1 (shift (lambda (k) (k 5)))))
  6)

(test-end 'control-dynamic)
