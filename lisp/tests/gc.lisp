; tests/gc.lisp -- heap validation and deep printing stay bounded.

(test-begin 'gc-safety)

(define deep0 (make-list 200 0))
(write deep0)
(putc 10)

(assert 'gc-deep-head (car deep0) 0)

; Runtime error recovery after a type fault.
(car 42)

(assert 'gc-after-err (+ 3 4) 7)

(test-end 'gc-safety)
