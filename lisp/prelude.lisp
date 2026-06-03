; prelude.lisp -- small Scheme-style library for the four-type interpreter.
; Normally loaded via run-tests.sh (after harness.lisp). Manual load:
;     cat lisp/prelude.lisp | sim lisp/build/lisp.bin

(define list? (lambda (x)
  (cond ((null? x) true)
        ((pair? x) (list? (cdr x)))
        (else nil))))

(define length (lambda (l)
  (cond ((null? l) 0)
        (else (+ 1 (length (cdr l)))))))

(define append (lambda (a b)
  (cond ((null? a) b)
        (else (cons (car a) (append (cdr a) b))))))

(define reverse (lambda (l)
  (cond ((null? l) nil)
        (else (append (reverse (cdr l)) (cons (car l) nil))))))

(define memq (lambda (x l)
  (cond ((null? l) nil)
        ((eq? x (car l)) l)
        (else (memq x (cdr l))))))

(define assq (lambda (x al)
  (cond ((null? al) nil)
        ((eq? x (car (car al))) (car al))
        (else (assq x (cdr al))))))

(define member (lambda (x l)
  (cond ((null? l) nil)
        ((equal? x (car l)) l)
        (else (member x (cdr l))))))

(define assoc (lambda (x al)
  (cond ((null? al) nil)
        ((equal? x (car (car al))) (car al))
        (else (assoc x (cdr al))))))

(define list-tail (lambda (l n)
  (cond ((= n 0) l)
        ((null? l) nil)
        (else (list-tail (cdr l) (- n 1))))))

(define list-ref (lambda (l n)
  (car (list-tail l n))))

(define list-copy (lambda (l)
  (cond ((null? l) nil)
        (else (cons (car l) (list-copy (cdr l)))))))

(define make-list (lambda (n fill)
  (cond ((= n 0) nil)
        (else (cons fill (make-list (- n 1) fill))))))

(define abs (lambda (n)
  (cond ((< n 0) (- 0 n))
        (else n))))

(define max (lambda (a b) (if (> a b) a b)))
(define min (lambda (a b) (if (< a b) a b)))

(define positive? (lambda (n) (> n 0)))
(define negative? (lambda (n) (< n 0)))
(define odd? (lambda (n) (= (mod n 2) 1)))
(define even? (lambda (n) (= (mod n 2) 0)))

(define boolean? (lambda (x)
  (cond ((eq? x true) true)
        ((eq? x nil) true)
        (else nil))))
(define symbol? (lambda (x) (and (not (pair? x)) (not (number? x)) (not (null? x))
                                 (not (boolean? x)))))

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

; write-string -- emit a string (a list of fixnum-chars, e.g. a "..." literal)
; byte by byte. The output complement to the reader's string literals, since a
; string otherwise prints as its raw fixnum list. Recurs directly rather than via
; for-each because putc is a primitive recognised only in operator position --
; it is not a first-class value that could be passed as an argument. The tail
; call keeps this O(1) in control stack for long strings.
(define write-string (lambda (s)
  (cond ((null? s) nil)
        (else (begin (putc (car s)) (write-string (cdr s)))))))

nil
