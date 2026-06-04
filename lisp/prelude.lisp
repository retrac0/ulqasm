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

(define append2 (lambda (a b)
  (cond ((null? a) b)
        (else (cons (car a) (append2 (cdr a) b))))))

; n-ary append: (append) -> (), (append l) -> l, else fold the lists pairwise.
(define append (lambda ls
  (cond ((null? ls) nil)
        ((null? (cdr ls)) (car ls))
        (else (append2 (car ls) (apply append (cdr ls)))))))

(define reverse-acc (lambda (l acc)
  (cond ((null? l) acc)
        (else (reverse-acc (cdr l) (cons (car l) acc))))))
(define reverse (lambda (l) (reverse-acc l nil)))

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

(define max2 (lambda (a b) (if (> a b) a b)))
(define min2 (lambda (a b) (if (< a b) a b)))
(define max-list (lambda (l)
  (cond ((null? (cdr l)) (car l))
        (else (max2 (car l) (max-list (cdr l)))))))
(define min-list (lambda (l)
  (cond ((null? (cdr l)) (car l))
        (else (min2 (car l) (min-list (cdr l)))))))
; n-ary, at least one argument: (max 3 7 2) -> 7
(define max (lambda ls (max-list ls)))
(define min (lambda ls (min-list ls)))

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

; ---------------------------------------------------------------------------
; Tier 1: structural equality, eqv variants, and list combinators.
; (cadr / caddr / cadddr / cddr are primitives -- see primops.s -- not here.)
; ---------------------------------------------------------------------------

; equal? -- structural (deep) equality. member/assoc above depend on it.
; (Also in harness.lisp, for the prelude-less core suite; this copy makes the
; prelude self-contained, e.g. for `make run`.)
(define equal? (lambda (a b)
  (cond ((eq? a b) true)
        ((and (pair? a) (pair? b))
         (and (equal? (car a) (car b)) (equal? (cdr a) (cdr b))))
        ((and (number? a) (number? b)) (= a b))
        (else nil))))

(define memv (lambda (x l)
  (cond ((null? l) nil)
        ((eqv? x (car l)) l)
        (else (memv x (cdr l))))))
(define assv (lambda (x al)
  (cond ((null? al) nil)
        ((eqv? x (car (car al))) (car al))
        (else (assv x (cdr al))))))

(define last-pair (lambda (l)
  (cond ((null? (cdr l)) l)
        (else (last-pair (cdr l))))))
(define last (lambda (l) (car (last-pair l))))

(define take (lambda (l n)
  (cond ((= n 0) nil)
        ((null? l) nil)
        (else (cons (car l) (take (cdr l) (- n 1)))))))
(define drop (lambda (l n) (list-tail l n)))

(define filter (lambda (pred l)
  (cond ((null? l) nil)
        ((pred (car l)) (cons (car l) (filter pred (cdr l))))
        (else (filter pred (cdr l))))))
(define remove (lambda (pred l)
  (cond ((null? l) nil)
        ((pred (car l)) (remove pred (cdr l)))
        (else (cons (car l) (remove pred (cdr l)))))))
(define find (lambda (pred l)
  (cond ((null? l) nil)
        ((pred (car l)) (car l))
        (else (find pred (cdr l))))))
(define any (lambda (pred l)
  (cond ((null? l) nil)
        ((pred (car l)) true)
        (else (any pred (cdr l))))))
(define every (lambda (pred l)
  (cond ((null? l) true)
        ((pred (car l)) (every pred (cdr l)))
        (else nil))))
(define count (lambda (pred l)
  (cond ((null? l) 0)
        ((pred (car l)) (+ 1 (count pred (cdr l))))
        (else (count pred (cdr l))))))

; reduce: (reduce f default lst). Empty -> default; else a left fold seeded with
; the first element, applying (f elem acc).
(define reduce (lambda (f default l)
  (cond ((null? l) default)
        (else (fold-left (lambda (acc x) (f x acc)) (car l) (cdr l))))))

(define append-map (lambda (f l)
  (cond ((null? l) nil)
        (else (append (f (car l)) (append-map f (cdr l)))))))
(define flatten (lambda (l)
  (cond ((null? l) nil)
        ((pair? (car l)) (append (flatten (car l)) (flatten (cdr l))))
        (else (cons (car l) (flatten (cdr l)))))))

(define range (lambda (lo hi)          ; the half-open interval [lo, hi)
  (cond ((>= lo hi) nil)
        (else (cons lo (range (+ lo 1) hi))))))
(define iota (lambda (n) (range 0 n)))

; ---------------------------------------------------------------------------
; number <-> string.  A "string" here is a list of fixnum char codes (#\0 is 48),
; so these build / consume ordinary lists.  string->number returns nil on a
; non-numeric (or empty) input, R7RS-style.
; ---------------------------------------------------------------------------
(define digit->char (lambda (d)        ; 0..15 -> '0'..'9','a'..'f' (48='0' 97='a')
  (cond ((< d 10) (+ d 48))
        (else (+ (- d 10) 97)))))
(define n->s-digits (lambda (n radix acc)   ; n > 0; prepend least-significant digit
  (cond ((= n 0) acc)
        (else (n->s-digits (quotient n radix) radix
                           (cons (digit->char (mod n radix)) acc))))))
(define n->s-radix (lambda (n radix)
  (cond ((= n 0) (cons 48 nil))                              ; 48='0'
        ((< n 0) (cons 45 (n->s-digits (- 0 n) radix nil)))  ; 45='-'
        (else (n->s-digits n radix nil)))))
; number->string: (number->string n) is decimal; (number->string n radix) is
; base 2-16 (digits >9 are lowercase a-f), matching string->number's radix arg.
(define number->string (lambda args
  (n->s-radix (car args)
              (if (null? (cdr args)) 10 (cadr args)))))

; char->digit: value of a digit char in [0,15] (handles a-f / A-F), else -1.
(define char->digit (lambda (c)
  (cond ((and (>= c 48) (<= c 57)) (- c 48))           ; '0'..'9'
        ((and (>= c 97) (<= c 102)) (+ 10 (- c 97)))   ; 'a'..'f'
        ((and (>= c 65) (<= c 70)) (+ 10 (- c 65)))    ; 'A'..'F'
        (else -1))))
(define s->n-digits? (lambda (s radix)   ; every char a valid digit < radix
  (cond ((null? s) true)
        (else (let ((d (char->digit (car s))))
                (cond ((< d 0) nil)
                      ((>= d radix) nil)
                      (else (s->n-digits? (cdr s) radix))))))))
(define s->n-acc (lambda (s radix acc)
  (cond ((null? s) acc)
        (else (s->n-acc (cdr s) radix (+ (* acc radix) (char->digit (car s))))))))
(define s->n-prefix-radix (lambda (c)    ; radix for a #<c> prefix char, else 0
  (cond ((or (= c 120) (= c 88)) 16)     ; x X
        ((or (= c 98) (= c 66)) 2)       ; b B
        ((or (= c 111) (= c 79)) 8)      ; o O
        ((or (= c 100) (= c 68)) 10)     ; d D
        (else 0))))
(define s->n-signed (lambda (s radix)    ; optional leading '-' then radix digits
  (cond ((null? s) nil)
        ((= (car s) 45)                  ; '-'
         (if (and (pair? (cdr s)) (s->n-digits? (cdr s) radix))
             (- 0 (s->n-acc (cdr s) radix 0))
             nil))
        ((s->n-digits? s radix) (s->n-acc s radix 0))
        (else nil))))
(define s->n-with-radix (lambda (s radix)
  (cond ((null? s) nil)
        ; an embedded #x/#b/#o/#d prefix overrides the radix argument
        ((and (= (car s) 35) (pair? (cdr s))    ; '#'
              (> (s->n-prefix-radix (cadr s)) 0))
         (s->n-signed (cddr s) (s->n-prefix-radix (cadr s))))
        (else (s->n-signed s radix)))))
; string->number: (string->number s) parses decimal; (string->number s radix)
; parses in base 2-16; an embedded #x/#b/#o/#d prefix overrides radix (R7RS-style).
; Returns nil on malformed or empty input.
(define string->number (lambda args
  (s->n-with-radix (car args)
                   (if (null? (cdr args)) 10 (cadr args)))))

nil
