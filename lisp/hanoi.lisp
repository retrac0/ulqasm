; hanoi.lisp -- Tower of Hanoi for the typed Lisp interpreter.
;
;     cat lisp/hanoi.lisp | sim lisp/build/lisp.bin
;     make -C lisp hanoi
;
; Pegs are numbered 0, 1, 2 (shown as A, B, C).  Each line is one move of disk N
; from peg F to peg T.  Default: 5 disks, move the whole stack from peg 0 to peg 2.
;
; Text is emitted with string literals via write-string, and pegs/punctuation
; with character literals (#\A, #\space, ...).  The bare REPL does not load the
; prelude, so the demo defines write-string itself.

(define write-string (lambda (s)
  (cond ((null? s) nil)
        (else (begin (putc (car s)) (write-string (cdr s)))))))

(define peg-char (lambda (p)
  (cond ((= p 0) #\A)
        ((= p 1) #\B)
        (else #\C))))

(define print-move (lambda (disk from to)
  (begin
    (write-string "Move ")
    (display disk)
    (putc #\space)
    (putc (peg-char from))
    (write-string " -> ")
    (putc (peg-char to))
    (putc #\newline)
    nil)))

(letrec ((hanoi (lambda (n from to spare)
           (cond ((= n 0) nil)
                 (else (begin
                          (hanoi (- n 1) from spare to)
                          (print-move n from to)
                          (hanoi (- n 1) spare to from)))))))
  (hanoi 5 0 2 1))
