; tests/core.lisp -- primitives, definitions, equivalence, booleans, symbols.

(test-begin 'core-primitives)

(assert 'nil-literal nil nil)
(assert 'fixnum-zero 0 0)
(assert 'fixnum-pos 42 42)
(assert 'fixnum-neg -7 -7)
(assert 'quote-list (quote (a b c)) (quote (a b c)))
(assert 'quote-shorthand '(x y) '(x y))
(assert 'empty-list () nil)
(assert 'lambda-apply ((lambda (x) x) 99) 99)
(assert 'variadic-lambda ((lambda x x) 3) '(3))
(assert 'if-as-value
  ((if nil (lambda (a b) (fx+ a b)) (lambda (a b) (fx* a b))) 3 4)
  12)

(test-end 'core-primitives)

(test-begin 'core-define)

(define id (lambda (x) x))
(assert 'id-apply (id 99) 99)
(define (dbl x) (fx+ x x))
(assert 'define-shorthand (dbl 21) 42)
; A define whose value references another variable must bind the *named* var:
; evaluating the value walks symbols (clobbering the name register), so the
; binding has to be written under the saved name, not the last one looked up.
(define def-base 7)
(define def-next (fx+ def-base 1))
(assert 'define-value-ref def-next 8)
(assert 'define-no-clobber def-base 7)

(test-end 'core-define)

(test-begin 'core-internal-define)

; A define inside a body must persist to the rest of that body. (It used to be
; dropped: define extended a copy of the environment that was discarded when the
; define's own eval frame returned -- see define.s / Architecture.md on cenv.)
(assert 'idef-sequential
  ((lambda (x) (define y (fx* x 2)) (define z (fx+ y 1)) (fx+ y z)) 5)
  21)
; Each internal define sees the parameters and the earlier internal defines.
(assert 'idef-param-ref
  ((lambda (a) (define b (fx+ a 1)) (define c (fx* b b)) (list a b c)) 3)
  '(3 4 16))
; Function-form internal define, self-recursive (letrec* semantics: the name is
; in scope within its own body).
(assert 'idef-recursive
  ((lambda (n)
     (define (loop i acc) (if (fx> i n) acc (loop (fx+ i 1) (fx+ acc i))))
     (loop 1 0))
   10)
  55)
; Mutually recursive internal defines resolve each other (forward reference).
(assert 'idef-mutual
  ((lambda (n)
     (define (evn? k) (if (fx= k 0) 'yes (odd? (fx- k 1))))
     (define (odd? k) (if (fx= k 0) 'no (evn? (fx- k 1))))
     (evn? n))
   10)
  'yes)
; A value-form internal define may be a self-referential lambda.
(assert 'idef-self-lambda
  ((lambda (n)
     (define f (lambda (k) (if (fx= k 0) 1 (fx* k (f (fx- k 1))))))
     (f n))
   5)
  120)
; An internal define shadows an outer binding without leaking out of the body.
(define idef-outer 100)
(assert 'idef-shadow ((lambda () (define idef-outer 1) idef-outer)) 1)
(assert 'idef-no-leak idef-outer 100)
; Internal define is also allowed in a let body.
(assert 'idef-in-let
  (let ((p 2)) (define q (fx+ p 3)) (define r (fx* q 2)) (list p q r))
  '(2 5 10))

(test-end 'core-internal-define)

(test-begin 'core-equivalence)

(assert 'eqv-fixnum (eqv? 2 2) true)
(assert 'eqv-sym (eqv? 'a 'a) true)
(assert 'eq-sym (eq? 'a 'a) true)
(assert 'eq-cons (eq? '(a) '(a)) nil)
(assert 'equal-list (equal? '(a (b) c) '(a (b) c)) true)
(assert 'equal-fixnum (equal? 2 2) true)

(test-end 'core-equivalence)

(test-begin 'core-booleans)

(assert 'not-f (not nil) true)
(assert 'not-t (not true) nil)
(assert 'booleanq-t (boolean? true) true)
(assert 'booleanq-f (boolean? nil) true)
(assert 'booleanq-n (boolean? 0) nil)

(test-end 'core-booleans)

(test-begin 'core-symbols)

(assert 'symbolq (symbol? 'foo) true)
(assert 'symbolq-f (symbol? 42) nil)
(assert 'pairq-cons (pair? '(z)) true)
(assert 'nullq-nil (null? nil) true)

(test-end 'core-symbols)
