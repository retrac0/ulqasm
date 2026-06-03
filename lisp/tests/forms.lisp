; tests/forms.lisp -- derived forms added in the R7RS pass:
; when, unless, named let, and cond with =>.

(test-begin 'forms-when-unless)

(assert 'when-true (when (= 1 1) 'a 'b) 'b)
(assert 'when-false (when nil 'x) nil)
(assert 'unless-false (unless nil 7) 7)
(assert 'unless-true (unless true 7) nil)

(test-end 'forms-when-unless)

(test-begin 'forms-named-let)

(assert 'named-let-sum
  (let loop ((i 0) (acc 0)) (if (= i 5) acc (loop (+ i 1) (+ acc i))))
  10)
(assert 'named-let-fact
  (let fact ((n 5) (a 1)) (if (= n 0) a (fact (- n 1) (* a n))))
  120)

(test-end 'forms-named-let)

(test-begin 'forms-cond-arrow)

; builtins (car, cdr) are not first-class closures; use lambdas as procs
(assert 'cond-arrow (cond ((assq 'b '((a 1) (b 2))) => (lambda (p) (cdr p))) (else 'no)) '(2))
(assert 'cond-arrow-skip (cond (nil => (lambda (x) x)) (10 => (lambda (n) (* n 2)))) 20)

(test-end 'forms-cond-arrow)
