; tests.lisp -- R7RS-oriented self-checking suite for the typed Lisp interpreter.
;
; Run via bootstrap (loads harness.lisp + prelude.lisp first):
;     lisp/run-tests.sh
;     make -C lisp test

(test-begin 'sec-4-1-primitives)

(assert 'nil-literal nil nil)
(assert 'fixnum-zero 0 0)
(assert 'fixnum-pos 42 42)
(assert 'fixnum-neg -7 -7)
(assert 'quote-list (quote (a b c)) (quote (a b c)))
(assert 'quote-shorthand '(x y) '(x y))
(assert 'empty-list () nil)
(assert 'if-false-macro
  ((if #f (lambda (a b) (+ a b)) (lambda (a b) (* a b))) 3 4)
  12)
(assert 'lambda-apply ((lambda (x) x) 99) 99)
(assert 'variadic-lambda ((lambda x x) 3) '(3))

(test-end 'sec-4-1-primitives)

(test-begin 'sec-4-2-derived)

(assert 'cond-first (cond ((pair? 'x) 'no) (else 'yes)) 'yes)
(assert 'if-true (if #t 1 2) 1)
(assert 'if-false (if #f 1 2) 2)
(assert 'begin-seq (begin 10 20 30) 30)
(assert 'and-true (and (= 2 2) (> 2 1)) #t)
(assert 'and-false (and (= 2 2) (< 2 1)) nil)
(assert 'and-empty (and) #t)
(assert 'or-true (or #f (= 2 2)) #t)
(assert 'or-false (or #f #f) nil)
(assert 'or-empty (or) nil)
(assert 'let-simple (let ((x 2) (y 3)) (* x y)) 6)
(assert 'letstar (let ((x 2) (y 3)) (let* ((x 7) (z (+ x y))) (* z x))) 70)
(assert 'letrec-even
  (letrec ((even? (lambda (n) (if (= n 0) #t (odd? (- n 1)))))
           (odd?  (lambda (n) (if (= n 0) nil (even? (- n 1))))))
    (even? 88))
  #t)
(assert 'case-match (case (* 2 3) ((2 3 5 7) 'prime) ((1 4 6) 'composite)) 'composite)
(assert 'case-else (case 'z ((a) 'vowel) (else 'other)) 'other)

(define counter 0)
(assert 'setbang (begin (set! counter (+ counter 1)) counter) 1)

(test-end 'sec-4-2-derived)

(test-begin 'sec-5-define)

(define id (lambda (x) x))
(assert 'id-apply (id 99) 99)

(define (dbl x) (+ x x))
(assert 'define-shorthand (dbl 21) 42)

(test-end 'sec-5-define)

(test-begin 'sec-6-1-equivalence)

(assert 'eqv-fixnum (eqv? 2 2) #t)
(assert 'eqv-sym (eqv? 'a 'a) #t)
(assert 'eq-sym (eq 'a 'a) #t)
(assert 'eq-cons (eq '(a) '(a)) nil)
(assert 'equal-list (equal? '(a (b) c) '(a (b) c)) #t)
(assert 'equal-fixnum (equal? 2 2) #t)

(test-end 'sec-6-1-equivalence)

(test-begin 'sec-6-2-numbers)

(assert 'add-simple (+ 2 3) 5)
(assert 'add-variadic (+ 2 3 4) 9)
(assert 'mul-variadic (* 2 3 4) 24)
(assert 'sub-simple (- 10 4) 6)
(assert 'mul-simple (* 6 7) 42)
(assert 'div-trunc (/ 20 3) 6)
(assert 'mod-simple (mod 20 3) 2)
(assert 'modulo-pos (modulo 13 4) 1)
(assert 'modulo-neg (modulo -13 4) -1)
(assert 'rem-simple (remainder 20 3) 2)
(assert 'quotient-prim (quotient 20 3) 6)
(assert 'zeroq (zero? 0) #t)
(assert 'zeroq-f (zero? 1) nil)
(assert 'numberq (number? 42) #t)
(assert 'numberq-f (number? 'x) nil)
(assert 'abs-neg (abs -7) 7)
(assert 'max2 (max 3 4) 4)
(assert 'min2 (min 3 4) 3)
(assert 'oddq (odd? 7) #t)
(assert 'evenq (even? 8) #t)
(assert 'positiveq (positive? 1) #t)
(assert 'negativeq (negative? -1) #t)
(assert 'gt-num (> 5 2) #t)
(assert 'eq-num (= 5 5) #t)
(assert 'lt-signed (< -3 2) #t)

(test-end 'sec-6-2-numbers)

(test-begin 'sec-6-3-booleans)

(assert 'not-f (not #f) #t)
(assert 'not-t (not #t) nil)
(assert 'booleanq-t (boolean? #t) #t)
(assert 'booleanq-f (boolean? #f) #t)
(assert 'booleanq-n (boolean? 0) nil)

(test-end 'sec-6-3-booleans)

(test-begin 'sec-6-4-lists)

(assert 'car-prim (car '(p q r)) 'p)
(assert 'cdr-prim (cdr '(p q r)) '(q r))
(assert 'cons-list (cons 'h '(i j)) '(h i j))
(assert 'list-prim (list 'a (+ 3 4) 'c) '(a 7 c))
(assert 'listq-proper (list? '(a b c)) #t)
(assert 'listq-nil (list? nil) #t)
(assert 'listq-improper (list? '(a . b)) nil)
(assert 'length-prim (length '(a b c d)) 4)
(assert 'append-prim (append '(x) '(y)) '(x y))
(assert 'reverse-prim (reverse '(a b c)) '(c b a))
(assert 'memq-prim (memq 'b '(a b c)) '(b c))
(assert 'assq-prim (assq 'b '((a 1) (b 2))) '(b 2))
(assert 'map-prim (map (lambda (x) (* x 2)) '(1 2 3)) '(2 4 6))
(assert 'list-ref-prim (list-ref '(a b c) 1) 'b)
(assert 'list-tail-prim (list-tail '(a b c d) 2) '(c d))
(assert 'list-copy-prim (equal? (list-copy '(1 2 3)) '(1 2 3)) #t)

(define mut-list (list 'a 'b 'c))
(set-cdr! (cdr mut-list) 'tail)
(assert 'listq-mutated (list? mut-list) nil)

(test-end 'sec-6-4-lists)

(test-begin 'sec-6-5-symbols)

(assert 'symbolq (symbol? 'foo) #t)
(assert 'symbolq-f (symbol? 42) nil)
(assert 'pairq-cons (pair? '(z)) #t)
(assert 'nullq-nil (null? nil) #t)

(test-end 'sec-6-5-symbols)

(test-begin 'sec-io-errors)

(begin (putc 64) (putc 10) nil)
(assert 'putc-ret nil nil)

(+ 1 (quote not-a-number))
(assert 'after-type-err (+ 2 3) 5)

(define five 5)
(five 1)
(assert 'after-fn-err (+ 2 3) 5)

(test-end 'sec-io-errors)

(test-begin 'sec-control)

(assert 'fluid-let-simple (fluid-let ((x 10)) (+ x 1)) 11)
(assert 'fluid-let-in-add (+ (fluid-let ((x 10)) x) 1) 11)
(assert 'fluid-let-shadow
  (let ((x 1))
    (fluid-let ((x 10)) x))
  10)
(assert 'guard-ok (guard (e (else 99)) (+ 2 3)) 5)
(assert 'guard-signal (guard (e (else 99)) (signal 42)) 99)
(assert 'reset-shift
  (reset (+ 1 (shift (lambda (k) (k 5)))))
  6)

(test-end 'sec-control)

0
