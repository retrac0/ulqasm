; tests/numbers.lisp -- fixnum arithmetic, comparisons, predicates.

(test-begin 'numbers)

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
(assert 'zeroq (zero? 0) true)
(assert 'zeroq-f (zero? 1) nil)
(assert 'numberq (number? 42) true)
(assert 'numberq-f (number? 'x) nil)
(assert 'abs-neg (abs -7) 7)
(assert 'max2 (max 3 4) 4)
(assert 'min2 (min 3 4) 3)
(assert 'oddq (odd? 7) true)
(assert 'evenq (even? 8) true)
(assert 'positiveq (positive? 1) true)
(assert 'negativeq (negative? -1) true)
(assert 'gt-num (> 5 2) true)
(assert 'eq-num (= 5 5) true)
(assert 'lt-signed (< -3 2) true)
(assert 'div-neg (/ -20 3) -6)
(assert 'mod-neg (mod -20 3) -2)
(assert 'wrap-mul (* 20000 20000) 400000000)

; Regression: a variadic + / * fold of 3+ operands must keep its running total
; across the evaluation of an operand that calls a user procedure -- whose own
; arithmetic clobbers the na/nb/nr scratch registers. Before the fold spilled the
; accumulator (as a tagged fixnum) around `call eval`, these returned garbage.
(define thru (lambda (x) (if (> x -1) x x)))    ; identity that runs arithmetic
(assert 'add-fold-usercall (+ (thru 100) (thru 200) (thru 300)) 600)
(assert 'add-fold-usercall-first (+ (thru 50) 0 0) 50)
(assert 'mul-fold-usercall (* (thru 2) (thru 3) (thru 4)) 24)
(assert 'mul-fold-usercall-neg (* (thru 2) (thru -3) (thru 4)) -24)
(assert 'add-fold-nested (+ (thru (+ 1 1)) (thru (* 2 5)) 100) 112)

(test-end 'numbers)

; --- bignums: the integer tower above the fixnum base -----------------------
; Values past the 30-bit fixnum range (|n| > 536870911) promote to (*bignum*...)
; automatically; results that fall back in range demote to fixnums.  Big LITERALS
; work here because the suite reads through the Lisp reader (string->number),
; whose generic + / * overflow into bignums.
(test-begin 'bignums)

(define big-fact (lambda (n acc) (if (= n 0) acc (big-fact (- n 1) (* acc n)))))

(assert 'big-promote-pred  (bignum? (* 1000000 1000000)) true)
(assert 'big-not-fixnum    (fixnum? (* 1000000 1000000)) nil)
(assert 'big-is-number     (number? (* 1000000 1000000)) true)
(assert 'big-is-integer    (integer? (* 1000000 1000000)) true)
(assert 'big-mul-value     (* 1000000 1000000) 1000000000000)
(assert 'big-literal       (bignum? 1000000000000) true)
(assert 'big-add-overflow  (+ 536870911 1) 536870912)
(assert 'big-add           (+ 999999999999 1) 1000000000000)
(assert 'big-sub-demotes   (fixnum? (- 1000000000000 999999999999)) true)
(assert 'big-sub-value     (- 1000000000000 999999999999) 1)
(assert 'big-negative      (* -1000000 1000000) -1000000000000)
(assert 'big-eq            (= (* 1000000 1000000) 1000000000000) true)
(assert 'big-neq           (= (* 1000000 1000000) 1000000000001) nil)
(assert 'big-lt            (< 999999999999 1000000000000) true)
(assert 'big-gt            (> (* 1000000 1000001) (* 1000000 1000000)) true)
(assert 'big-lt-neg        (< -1000000000000 0) true)
(assert 'big-mixed-eq      (= (+ 1 (* 1000000 1000000)) 1000000000001) true)
(assert 'big-zero?         (zero? (- (* 1000000 1000000) 1000000000000)) true)
(assert 'big-fixnum-keeps  (fixnum? (+ 1 2)) true)
; decimal rendering: '1' (49) then twelve '0' (48)
(assert 'big-number->string (number->string 1000000000000)
        (quote (49 48 48 48 48 48 48 48 48 48 48 48 48)))
(assert 'big-roundtrip     (= (string->number (number->string (big-fact 18 1)))
                              (big-fact 18 1)) true)
(assert 'big-fact20        (big-fact 20 1) 2432902008176640000)

(test-end 'bignums)
