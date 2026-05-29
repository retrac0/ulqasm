; decimal.lisp -- symbolic decimal arithmetic for the demos/13_protolisp.s
; interpreter.  Load it by piping this file (followed by your own
; expressions) into the interpreter, e.g.
;
;     cat demos/decimal.lisp - | sim demos/build/13_protolisp.bin
;
; Representation (everything is symbolic -- no numbers, no other types):
;   * a DIGIT is a list of 0..9 tally symbols `i`, so its value is its length:
;         0 = ()        3 = (i i i)        9 = (i i i i i i i i i)
;   * a NUMBER is a list of digits, most-significant digit first:
;         25 = ((i i) (i i i i i))      407 = ((i i i i) () (i i i i i i i))
;   * canonical numbers carry no leading (most-significant) zero digits;
;     zero is the empty list ().
;
; Public operators on unsigned integers:
;   (plus  a b)   a + b
;   (minus a b)   a - b        (assumes a >= b)
;   (times a b)   a * b
;   (eqn   a b)   numeric equality (t / nil)

; --- generic list utilities ------------------------------------------------

(define null (lambda (x) (eq x nil)))

(define and (lambda (x y) (cond (x y) (t nil))))

(define append (lambda (x y)
  (cond ((null x) y)
        (t (cons (car x) (append (cdr x) y))))))

(define revh (lambda (l a)
  (cond ((null l) a)
        (t (revh (cdr l) (cons (car l) a))))))
(define rev (lambda (l) (revh l nil)))

(define equal (lambda (x y)
  (cond ((atom x) (eq x y))
        ((atom y) nil)
        ((equal (car x) (car y)) (equal (cdr x) (cdr y)))
        (t nil))))

; --- digit arithmetic, done on unary tally lists ---------------------------

(define ten (quote (i i i i i i i i i i)))
(define one (quote (i)))

; ge a b : t when tally list a is at least as long as b  (value a >= value b).
(define ge (lambda (a b)
  (cond ((null b) t)
        ((null a) nil)
        (t (ge (cdr a) (cdr b))))))

; tsub a b : drop (length b) tallies off a   (requires value a >= value b).
(define tsub (lambda (a b)
  (cond ((null b) a)
        (t (tsub (cdr a) (cdr b))))))

; mod10 / div10 of a tally count (used to split a column sum into a digit and
; a carry).  A column sum is at most 9+9+1 = 19 for addition and at most
; 9*9+8 = 89 for multiplication, so div10 yields a single small digit.
(define mod10 (lambda (s)
  (cond ((ge s ten) (mod10 (tsub s ten)))
        (t s))))
(define div10 (lambda (s)
  (cond ((ge s ten) (cons i (div10 (tsub s ten))))
        (t nil))))

; dmul da db : tally list whose length is (len da) * (len db), i.e. the unary
; product of two digits (0..81).
(define dmul (lambda (da db)
  (cond ((null db) nil)
        (t (append da (dmul da (cdr db)))))))

; --- canonicalization ------------------------------------------------------

; norm : drop leading (most-significant) zero digits; () is canonical zero.
(define skipz (lambda (n)
  (cond ((null n) nil)
        ((null (car n)) (skipz (cdr n)))
        (t n))))
(define norm (lambda (n) (skipz n)))

; --- addition (operands processed least-significant digit first) -----------

; col a b c : the tally count for one column = car a + car b + carry c.
(define col (lambda (a b c) (append (car a) (append (car b) c))))

(define addc (lambda (a b c)
  (cond ((and (null a) (and (null b) (null c))) nil)
        (t (cons (mod10 (col a b c))
                 (addc (cdr a) (cdr b) (div10 (col a b c))))))))

; --- subtraction (a >= b; least-significant digit first) -------------------

; amt db br : how much to remove from a digit this column = db + borrow.
(define amt (lambda (db br) (append db br)))

; subd / borw : the result digit and the outgoing borrow for one column,
; given the minuend digit da and the amount m to subtract.
(define subd (lambda (da m)
  (cond ((ge da m) (tsub da m))
        (t (tsub (append da ten) m)))))
(define borw (lambda (da m)
  (cond ((ge da m) nil)
        (t one))))

(define subb (lambda (a b br)
  (cond ((and (null a) (and (null b) (null br))) nil)
        (t (cons (subd (car a) (amt (car b) br))
                 (subb (cdr a) (cdr b) (borw (car a) (amt (car b) br))))))))

; --- multiplication (least-significant digit first) ------------------------

; smul a db c : multiply the whole number a by a single digit db, threading a
; carry c, producing a number.
(define smul (lambda (a db c)
  (cond ((null a) (cond ((null c) nil) (t (cons c nil))))
        (t (cons (mod10 (append (dmul (car a) db) c))
                 (smul (cdr a) db (div10 (append (dmul (car a) db) c))))))))

; mul a b : long multiplication.  a*b = a*b0 + 10*(a*(rest of b)); multiplying
; by 10 is `cons nil` (prepend a zero digit in least-significant-first order).
(define mul (lambda (a b)
  (cond ((null b) nil)
        (t (addc (smul a (car b) nil)
                 (cons nil (mul a (cdr b)))
                 nil)))))

; --- public operators (numbers most-significant digit first, in and out) ---

(define plus  (lambda (a b) (norm (rev (addc (rev a) (rev b) nil)))))
(define minus (lambda (a b) (norm (rev (subb (rev a) (rev b) nil)))))
(define times (lambda (a b) (norm (rev (mul  (rev a) (rev b))))))
(define eqn   (lambda (a b) (equal (norm a) (norm b))))
