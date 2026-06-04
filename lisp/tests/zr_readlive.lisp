; tests/zr_readlive.lisp -- the live (read): it draws from the SAME shared line
; buffer the REPL parses, so a (read) inside an evaluated form consumes the next
; form(s) of input and hands the cursor back cleanly.  Each assertion is followed
; by the raw datum its (read) consumes.  Sorted next-to-last (only the tally
; follows) so the cursor interleaving cannot disturb another suite.

(test-begin 'lisp-read-live)

(assert 'live-num (read) 99)
99
(assert 'live-sym (read) (quote hello))
hello
(assert 'live-list (read) (quote (x y z)))
(x y z)
(assert 'live-nested (read) (quote (a (b c) d)))
(a (b c) d)
(assert 'live-write (write-to-string (read)) "(a b c)")
(a b c)

(test-end 'lisp-read-live)

nil
