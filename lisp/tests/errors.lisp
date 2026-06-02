; tests/errors.lisp -- runtime errors abort the form and the REPL continues.
; The bare (...) forms below deliberately raise; each is followed by an assert
; proving the session is healthy afterward.

(test-begin 'errors-recovery)

(begin (putc 64) (putc 10) nil)
(assert 'putc-ret nil nil)

(+ 1 (quote not-a-number))
(assert 'after-type-err (+ 2 3) 5)

(define five 5)
(five 1)
(assert 'after-fn-err (+ 2 3) 5)

(test-end 'errors-recovery)
