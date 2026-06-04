; tests/reader.lisp -- reader errors recover to the REPL (raise, not halt).

(test-begin 'reader-recovery)

(begin (quote (unclosed)

(assert 'reader-alive (+ 1 2) 3)

(test-end 'reader-recovery)
