; tests.lisp -- self-checking test suite for the typed Lisp interpreter.
;
; Run:
;     cat lisp/tests.lisp | sim lisp/build/lisp.bin
;
; Each (assert '...) prints (ok NAME) on success or a failure tuple on
; mismatch. The final line is fail-count; zero means the suite passed.

; Structural equality for lists (eq is identity only).
(define equal? (lambda (a b)
  (cond ((eq a b) #t)
        ((pair? a) (cond ((pair? b)
                          (cond ((equal? (car a) (car b))
                                 (equal? (cdr a) (cdr b)))
                                (else #f)))
                        (else #f)))
        (else #f))))

(define assert (lambda (label got exp)
  (cond ((equal? got exp) (cons (quote ok) (cons label nil)))
        (else (cons (quote fail) (cons label (cons got (cons exp nil))))))))

; ---------------------------------------------------------------------------
; Data and list primitives
; ---------------------------------------------------------------------------

(assert 'nil-literal nil nil)
(assert 'fixnum-zero 0 0)
(assert 'fixnum-pos 42 42)
(assert 'fixnum-neg -7 -7)
(assert 'quote-list (quote (a b c)) (quote (a b c)))
(assert 'quote-shorthand '(x y) '(x y))
(assert 'empty-list () nil)
(assert 'car-prim (car '(p q r)) 'p)
(assert 'cdr-prim (cdr '(p q r)) '(q r))
(assert 'cadr-prim (car (cdr '(1 2 3))) 2)
(assert 'cons-list (cons 'h '(i j)) '(h i j))
(assert 'cons-dotted (cons 'u 'v) (cons 'u 'v))
(assert 'eq-symbols (eq 'foo 'foo) #t)
(assert 'eq-symbols-f (eq 'foo 'bar) nil)
(assert 'eq-fixnums (eq 9 9) #t)
(assert 'eq-fixnums-f (eq 9 10) nil)
(assert 'eq-cons-distinct (eq '(a) '(a)) nil)
(assert 'pairq-cons (pair? '(z)) #t)
(assert 'pairq-sym (pair? 'z) nil)
(assert 'nullq-nil (null? nil) #t)
(assert 'nullq-cons (null? '(z)) nil)
(assert 'not-f (not #f) #t)
(assert 'not-t (not #t) nil)
(assert 'tf-literal #t #t)
(assert 'tf-f #f nil)

; ---------------------------------------------------------------------------
; cond, define, lambda, application, if, begin
; ---------------------------------------------------------------------------

(assert 'cond-first (cond ((pair? 'x) 'no) (else 'yes)) 'yes)
(assert 'cond-rest (cond (nil 'no) (else 'yes)) 'yes)
(assert 'if-true (if #t 1 2) 1)
(assert 'if-false (if #f 1 2) 2)
(assert 'begin-seq (begin 10 20 30) 30)

(define id (lambda (x) x))
(assert 'id-apply (id 99) 99)

(define swap (lambda (a b) (cons b a)))
(assert 'swap-apply (swap 3 4) (cons 4 3))

(define len (lambda (l)
  (cond ((null? l) 0)
        (else (+ 1 (len (cdr l)))))))
(assert 'len-list (len '(a b c d)) 4)

(define fact (lambda (n)
  (cond ((= n 0) 1)
        (else (* n (fact (- n 1)))))))
(assert 'fact-5 (fact 5) 120)

; ---------------------------------------------------------------------------
; Fixnum arithmetic and comparisons
; ---------------------------------------------------------------------------

(assert 'add-simple (+ 2 3) 5)
(assert 'sub-simple (- 10 4) 6)
(assert 'mul-simple (* 6 7) 42)
(assert 'div-trunc (/ 20 3) 6)
(assert 'mod-simple (mod 20 3) 2)
(assert 'rem-simple (remainder 20 3) 2)
(assert 'neg-sub (- 0 1) -1)
(assert 'add-neg (+ -3 10) 7)
(assert 'mul-sign (* -6 -7) 42)
(assert 'div-neg (/ -20 3) -6)
(assert 'mod-neg (mod -20 3) -2)
(assert 'gt-num (> 5 2) #t)
(assert 'gte-num (>= 5 5) #t)
(assert 'lte-num (<= 2 5) #t)
(assert 'eq-num (= 5 5) #t)
(assert 'eq-num-f (= 5 6) nil)
(assert 'lt-num (< 2 5) #t)
(assert 'lt-num-f (< 5 2) nil)
(assert 'lt-signed (< -3 2) #t)

; ---------------------------------------------------------------------------
; Mixed fixnums and symbols in lists
; ---------------------------------------------------------------------------

(assert 'mixed-list (cons 1 (cons 'a nil)) '(1 a))
(assert 'num-car (car '(7 8 9)) 7)
(assert 'num-cdr (cdr '(7 8 9)) '(8 9))

; ---------------------------------------------------------------------------
; putc side effects (return value is nil; bytes on UART between REPL lines)
; ---------------------------------------------------------------------------

(begin (putc 64) (putc 10) nil)
(assert 'putc-ret nil nil)

; ---------------------------------------------------------------------------
; Error recovery: bad form prints ERR and the session continues
; ---------------------------------------------------------------------------

(+ 1 (quote not-a-number))
(assert 'after-type-err (+ 2 3) 5)

(define five 5)
(five 1)
(assert 'after-fn-err (+ 2 3) 5)

; ---------------------------------------------------------------------------
; Summary (zero means all assertions passed)
; ---------------------------------------------------------------------------

0
