; tests/lists.lisp -- pairs, list primitives, and prelude list helpers.

(test-begin 'lists)

(assert 'car-prim (car '(p q r)) 'p)
(assert 'cdr-prim (cdr '(p q r)) '(q r))
(assert 'cons-list (cons 'h '(i j)) '(h i j))
(assert 'cons-dotted (cons 1 2) '(1 . 2))
(assert 'list-prim (list 'a (+ 3 4) 'c) '(a 7 c))
(assert 'listq-proper (list? '(a b c)) true)
(assert 'listq-nil (list? nil) true)
(assert 'listq-improper (list? '(a . b)) nil)
(assert 'length-prim (length '(a b c d)) 4)
(assert 'append-prim (append '(x) '(y)) '(x y))
(assert 'reverse-prim (reverse '(a b c)) '(c b a))
(assert 'memq-prim (memq 'b '(a b c)) '(b c))
(assert 'assq-prim (assq 'b '((a 1) (b 2))) '(b 2))
(assert 'map-prim (map (lambda (x) (* x 2)) '(1 2 3)) '(2 4 6))
(assert 'list-ref-prim (list-ref '(a b c) 1) 'b)
(assert 'list-tail-prim (list-tail '(a b c d) 2) '(c d))
(assert 'list-copy-prim (equal? (list-copy '(1 2 3)) '(1 2 3)) true)

(define mut-list (list 'a 'b 'c))
(set-cdr! (cdr mut-list) 'tail)
(assert 'listq-mutated (list? mut-list) nil)

(test-end 'lists)
