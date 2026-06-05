; numerics.lisp -- a small Scheme-style numeric tower built on the fixnum base.
;
; The interpreter's ASM layer exposes only FIXNUM primitives, now named fx+ fx-
; fx* fx/ fxquotient fxmod fxmodulo fxremainder fx= fx< fx> fx<= fx>= fxzero?
; fixnum? (see lisp/strings.s / lisp/dispatch.s).  This file defines the surface
; operators + - * / = < > <= >= quotient modulo remainder mod zero? number?
; integer? exact-integer? as ordinary Lisp functions that DISPATCH ON TYPE: the
; common two-fixnum case stays on the fast fx* path, and fixnum overflow promotes
; to a bignum.  "Fixnums at the base, the tower in Lisp."
;
; Loaded immediately after prelude.lisp (so it may use reverse / length / append
; / n->s-radix) and under the asm reader, so it stays in the bootstrap subset:
; fixnums, symbols, quote and lists only -- no string/#\/#x/dotted syntax.
;
; BIGNUM representation:  (*bignum* sign m0 m1 ... mk)
;   sign : 1 or -1
;   mi   : limbs, little-endian, base 10000 (m0 least significant)
; Always NORMALIZED: the most-significant limb is nonzero, and any value that
; fits a fixnum is demoted to one -- so a bignum is never 0 and never numerically
; equal to a fixnum.  Base 10000 keeps every limb product below the fixnum wrap
; modulus and makes decimal printing a plain limb concatenation.

(define num-base 10000)

; Fixnum range (30-bit signed): payload [-536870912, 536870911]. The magnitudes
; of those bounds, as little-endian base-10000 limb lists, are the demotion
; thresholds for a 3-limb magnitude.
(define num-fixmax-mag (cons 911 (cons 3687 (cons 5 nil))))   ; |536870911|
(define num-fixmin-mag (cons 912 (cons 3687 (cons 5 nil))))   ; |-536870912|

; ---------------------------------------------------------------------------
; Predicates
; ---------------------------------------------------------------------------
(define bignum? (lambda (x) (and (pair? x) (eq? (car x) (quote *bignum*)))))
(define number? (lambda (x) (or (fixnum? x) (bignum? x))))
(define integer? number?)
(define exact-integer? number?)

; ---------------------------------------------------------------------------
; Bignum accessors / constructor
; ---------------------------------------------------------------------------
(define big-sign (lambda (b) (cadr b)))
(define big-mag  (lambda (b) (cddr b)))           ; little-endian limb list
(define make-big (lambda (sign mag) (cons (quote *bignum*) (cons sign mag))))

; ---------------------------------------------------------------------------
; Magnitude helpers -- operate on little-endian limb lists (no trailing zeros).
; ---------------------------------------------------------------------------
(define mag-trim (lambda (m) (reverse (mag-strip (reverse m)))))   ; drop top zeros
(define mag-strip (lambda (r)                     ; r MSB-first: drop leading zeros
  (cond ((null? r) nil)
        ((fx= (car r) 0) (mag-strip (cdr r)))
        (else r))))

(define mag-add (lambda (a b) (mag-add-c a b 0)))
(define mag-add-c (lambda (a b carry)
  (cond ((and (null? a) (null? b))
         (cond ((fx= carry 0) nil) (else (cons carry nil))))
        (else (let ((da (cond ((null? a) 0) (else (car a))))
                    (db (cond ((null? b) 0) (else (car b))))
                    (ra (cond ((null? a) nil) (else (cdr a))))
                    (rb (cond ((null? b) nil) (else (cdr b)))))
                (let ((s (fx+ (fx+ da db) carry)))
                  (cons (fxmod s num-base)
                        (mag-add-c ra rb (fxquotient s num-base)))))))))

; mag-sub: a - b, ASSUMING a >= b; result trimmed.
(define mag-sub (lambda (a b) (mag-trim (mag-sub-b a b 0))))
(define mag-sub-b (lambda (a b borrow)
  (cond ((null? a) nil)
        (else (let ((db (cond ((null? b) 0) (else (car b))))
                    (rb (cond ((null? b) nil) (else (cdr b)))))
                (let ((d (fx- (fx- (car a) db) borrow)))
                  (cond ((fx< d 0) (cons (fx+ d num-base) (mag-sub-b (cdr a) rb 1)))
                        (else       (cons d              (mag-sub-b (cdr a) rb 0))))))))))

; mag-cmp: -1 if a<b, 0 if equal, 1 if a>b (a,b trimmed).
(define mag-cmp (lambda (a b)
  (let ((la (length a)) (lb (length b)))
    (cond ((fx< la lb) -1)
          ((fx> la lb) 1)
          (else (mag-cmp-rev (reverse a) (reverse b)))))))
(define mag-cmp-rev (lambda (a b)                 ; MSB-first, equal length
  (cond ((null? a) 0)
        ((fx< (car a) (car b)) -1)
        ((fx> (car a) (car b)) 1)
        (else (mag-cmp-rev (cdr a) (cdr b))))))

; b * k for a single limb k (0 <= k < base); little-endian, trimmed-ish.
(define mag-scale (lambda (b k) (mag-scale-c b k 0)))
(define mag-scale-c (lambda (b k carry)
  (cond ((null? b) (cond ((fx= carry 0) nil) (else (cons carry nil))))
        (else (let ((t (fx+ (fx* (car b) k) carry)))
                (cons (fxmod t num-base) (mag-scale-c (cdr b) k (fxquotient t num-base))))))))

; schoolbook multiply: sum of (a_i * b) each shifted i limbs.
(define mag-mul (lambda (a b)
  (cond ((null? a) nil)
        (else (mag-add (mag-scale b (car a))
                       (cons 0 (mag-mul (cdr a) b)))))))

; fix->mag: magnitude of a NON-NEGATIVE fixnum as a little-endian limb list.
(define fix->mag (lambda (n)
  (cond ((fx= n 0) nil)
        (else (cons (fxmod n num-base) (fix->mag (fxquotient n num-base)))))))

; fix->big: any fixnum -> (un-demoted) bignum rep.  FIXMIN is negated specially
; because |FIXMIN| is not itself a fixnum.
(define fix->big (lambda (n)
  (cond ((fx= n -536870912) (make-big -1 num-fixmin-mag))
        ((fx< n 0) (make-big -1 (fix->mag (fx- 0 n))))
        (else      (make-big 1  (fix->mag n))))))

(define ->big (lambda (x) (cond ((bignum? x) x) (else (fix->big x)))))

; ---------------------------------------------------------------------------
; Normalization: a (sign, trimmed magnitude) collapses to a fixnum when it fits,
; otherwise becomes a bignum.  The empty magnitude is the fixnum 0.
; ---------------------------------------------------------------------------
(define mag-fits? (lambda (sign mag)
  (let ((n (length mag)))
    (cond ((fx< n 3) true)
          ((fx> n 3) nil)
          (else (fx< (mag-cmp mag (cond ((fx< sign 0) num-fixmin-mag)
                                        (else num-fixmax-mag)))
                     1))))))                       ; mag <= threshold
; Horner from the most-significant limb. For negatives we accumulate the value
; negatively so the FIXMIN boundary never transiently overflows a fixnum.
(define mag->fix (lambda (sign mag)
  (cond ((fx< sign 0) (mag-horner-neg (reverse mag) 0))
        (else          (mag-horner-pos (reverse mag) 0)))))
(define mag-horner-pos (lambda (msb acc)
  (cond ((null? msb) acc)
        (else (mag-horner-pos (cdr msb) (fx+ (fx* acc num-base) (car msb)))))))
(define mag-horner-neg (lambda (msb acc)
  (cond ((null? msb) acc)
        (else (mag-horner-neg (cdr msb) (fx- (fx* acc num-base) (car msb)))))))
(define norm-big (lambda (sign mag)
  (cond ((null? mag) 0)
        ((mag-fits? sign mag) (mag->fix sign mag))
        (else (make-big sign mag)))))

; ---------------------------------------------------------------------------
; Bignum arithmetic (operands are bignum reps).
; ---------------------------------------------------------------------------
(define big-add (lambda (a b)
  (cond ((fx= (big-sign a) (big-sign b))
         (norm-big (big-sign a) (mag-add (big-mag a) (big-mag b))))
        (else (let ((c (mag-cmp (big-mag a) (big-mag b))))
                (cond ((fx= c 0) 0)
                      ((fx> c 0) (norm-big (big-sign a) (mag-sub (big-mag a) (big-mag b))))
                      (else      (norm-big (big-sign b) (mag-sub (big-mag b) (big-mag a))))))))))
(define big-neg (lambda (a) (make-big (fx- 0 (big-sign a)) (big-mag a))))
(define big-sub (lambda (a b) (big-add a (big-neg b))))
(define big-mul (lambda (a b)
  (norm-big (fx* (big-sign a) (big-sign b))
            (mag-trim (mag-mul (big-mag a) (big-mag b))))))

; ---------------------------------------------------------------------------
; Generic binary kernels: two-fixnum fast path + overflow promotion.
; ---------------------------------------------------------------------------
(define fxneg? (lambda (x) (fx< x 0)))
(define add-ovf? (lambda (a b r)        ; same-sign operands, result sign flipped
  (and (eq? (fxneg? a) (fxneg? b)) (not (eq? (fxneg? a) (fxneg? r))))))
(define sub-ovf? (lambda (a b r)        ; opposite-sign operands, result not a's sign
  (and (not (eq? (fxneg? a) (fxneg? b))) (not (eq? (fxneg? a) (fxneg? r))))))

(define gen-add (lambda (a b)
  (cond ((and (fixnum? a) (fixnum? b))
         (let ((r (fx+ a b)))
           (cond ((add-ovf? a b r) (big-add (fix->big a) (fix->big b))) (else r))))
        (else (big-add (->big a) (->big b))))))
(define gen-sub (lambda (a b)
  (cond ((and (fixnum? a) (fixnum? b))
         (let ((r (fx- a b)))
           (cond ((sub-ovf? a b r) (big-sub (fix->big a) (fix->big b))) (else r))))
        (else (big-sub (->big a) (->big b))))))
(define gen-mul (lambda (a b)
  (cond ((and (fixnum? a) (fixnum? b))
         (cond ((or (fx= a 0) (fx= b 0)) 0)
               (else (let ((r (fx* a b)))
                       (cond ((fx= (fxquotient r b) a) r)   ; division confirms no overflow
                             (else (big-mul (fix->big a) (fix->big b))))))))
        (else (big-mul (->big a) (->big b))))))

(define gen-eq (lambda (a b)
  (cond ((and (fixnum? a) (fixnum? b)) (fx= a b))
        ((and (bignum? a) (bignum? b))
         (and (fx= (big-sign a) (big-sign b))
              (fx= (mag-cmp (big-mag a) (big-mag b)) 0)))
        (else nil))))                    ; normalized: a fixnum never equals a bignum
(define big-lt (lambda (a b)
  (let ((sa (big-sign a)) (sb (big-sign b)))
    (cond ((fx< sa sb) true)
          ((fx> sa sb) nil)
          ((fx< sa 0) (fx> (mag-cmp (big-mag a) (big-mag b)) 0))   ; both negative
          (else       (fx< (mag-cmp (big-mag a) (big-mag b)) 0)))))) ; both positive
(define gen-lt (lambda (a b)
  (cond ((and (fixnum? a) (fixnum? b)) (fx< a b))
        (else (big-lt (->big a) (->big b))))))
(define gen-gt  (lambda (a b) (gen-lt b a)))
(define gen-lte (lambda (a b) (not (gen-lt b a))))
(define gen-gte (lambda (a b) (not (gen-lt a b))))

; Integer division is fixnum-only for now (bignum long division is deferred with
; the rest of the tower); a bignum operand raises rather than silently truncating.
(define num-div-unsupported (lambda () (raise (quote bignum-division-unsupported))))
(define gen-quotient  (lambda (a b) (cond ((and (fixnum? a) (fixnum? b)) (fxquotient a b))  (else (num-div-unsupported)))))
(define gen-remainder (lambda (a b) (cond ((and (fixnum? a) (fixnum? b)) (fxremainder a b)) (else (num-div-unsupported)))))
(define gen-modulo    (lambda (a b) (cond ((and (fixnum? a) (fixnum? b)) (fxmodulo a b))    (else (num-div-unsupported)))))
(define gen-mod       (lambda (a b) (cond ((and (fixnum? a) (fixnum? b)) (fxmod a b))       (else (num-div-unsupported)))))

; ---------------------------------------------------------------------------
; Surface operators (variadic, mirroring the old fixnum builtins' arities).
; ---------------------------------------------------------------------------
(define gen-fold (lambda (f acc l)
  (cond ((null? l) acc) (else (gen-fold f (f acc (car l)) (cdr l))))))
(define gen-chain (lambda (f a rest)     ; (f a b) and (f b c) and ...
  (cond ((null? rest) true)
        ((f a (car rest)) (gen-chain f (car rest) (cdr rest)))
        (else nil))))

(define + (lambda args (cond ((null? args) 0) (else (gen-fold gen-add (car args) (cdr args))))))
(define * (lambda args (cond ((null? args) 1) (else (gen-fold gen-mul (car args) (cdr args))))))
(define - (lambda args (cond ((null? args) 0)
                             ((null? (cdr args)) (gen-sub 0 (car args)))
                             (else (gen-fold gen-sub (car args) (cdr args))))))
(define / (lambda (a b) (gen-quotient a b)))
(define quotient gen-quotient)
(define remainder gen-remainder)
(define modulo gen-modulo)
(define mod gen-mod)

(define = (lambda args (gen-chain gen-eq  (car args) (cdr args))))
(define < (lambda args (gen-chain gen-lt  (car args) (cdr args))))
(define > (lambda args (gen-chain gen-gt  (car args) (cdr args))))
(define <= (lambda args (gen-chain gen-lte (car args) (cdr args))))
(define >= (lambda args (gen-chain gen-gte (car args) (cdr args))))

(define zero? (lambda (x) (cond ((fixnum? x) (fxzero? x)) (else nil))))   ; bignums are never 0

; ---------------------------------------------------------------------------
; number <-> chars.  number->chars is the raw-char-list renderer the printer
; calls; number->string overrides prelude's so it (and round-trips) handle
; bignums.  Both render bignums in decimal regardless of radix.
; ---------------------------------------------------------------------------
(define num-zeros (lambda (k) (cond ((fx< k 1) nil) (else (cons 48 (num-zeros (fx- k 1)))))))  ; '0'
(define num-pad4 (lambda (d)              ; limb 0..9999 as exactly four digits
  (let ((s (n->s-radix d 10))) (append (num-zeros (fx- 4 (length s))) s))))
(define big-limbs->chars (lambda (msb)    ; non-top limbs, MSB-first, each padded
  (cond ((null? msb) nil)
        (else (append (num-pad4 (car msb)) (big-limbs->chars (cdr msb)))))))
(define big->chars (lambda (b)
  (let ((msb (reverse (big-mag b))))
    (let ((body (append (n->s-radix (car msb) 10)        ; top limb unpadded
                        (big-limbs->chars (cdr msb)))))
      (cond ((fx< (big-sign b) 0) (cons 45 body)) (else body))))))   ; '-'

(define number->chars (lambda (n)
  (cond ((bignum? n) (big->chars n)) (else (n->s-radix n 10)))))
(define number->string (lambda args
  (let ((n (car args)))
    (cond ((bignum? n) (big->chars n))
          ((null? (cdr args)) (n->s-radix n 10))
          (else (n->s-radix n (cadr args)))))))

nil
