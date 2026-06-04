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
