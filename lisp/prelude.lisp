; prelude.lisp -- small Scheme-style library for the four-type interpreter.
; Load with: cat lisp/prelude.lisp | sim lisp/build/lisp.bin

(define list? (lambda (x) (or (null? x) (pair? x))))

(define length (lambda (l)
  (cond ((null? l) 0)
        (else (+ 1 (length (cdr l)))))))

(define append (lambda (a b)
  (cond ((null? a) b)
        (else (cons (car a) (append (cdr a) b))))))

(define reverse (lambda (l)
  (cond ((null? l) nil)
        (else (append (reverse (cdr l)) (cons (car l) nil))))))

(define equal? (lambda (a b)
  (cond ((eq a b) #t)
        ((pair? a) (cond ((pair? b)
                          (if (equal? (car a) (car b))
                              (equal? (cdr a) (cdr b))
                              #f))
                         (else #f)))
        (else #f))))

(define memq (lambda (x l)
  (cond ((null? l) nil)
        ((eq x (car l)) l)
        (else (memq x (cdr l))))))

(define assq (lambda (x al)
  (cond ((null? al) nil)
        ((eq x (car (car al))) (car al))
        (else (assq x (cdr al))))))

(define map (lambda (f l)
  (cond ((null? l) nil)
        (else (cons (f (car l)) (map f (cdr l)))))))

(define for-each (lambda (f l)
  (cond ((null? l) nil)
        (else (begin (f (car l)) (for-each f (cdr l)))))))

(define fold-left (lambda (f init l)
  (cond ((null? l) init)
        (else (fold-left f (f init (car l)) (cdr l))))))

(define fold-right (lambda (f init l)
  (cond ((null? l) init)
        (else (f (car l) (fold-right f init (cdr l)))))))

(define listq-ok (equal? (map (lambda (x) (* x 2)) '(1 2 3)) '(2 4 6)))
listq-ok
