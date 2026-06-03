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
  ((if nil (lambda (a b) (+ a b)) (lambda (a b) (* a b))) 3 4)
  12)

(test-end 'core-primitives)

(test-begin 'core-define)

(define id (lambda (x) x))
(assert 'id-apply (id 99) 99)
(define (dbl x) (+ x x))
(assert 'define-shorthand (dbl 21) 42)

(test-end 'core-define)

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
