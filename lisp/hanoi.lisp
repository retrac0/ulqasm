; hanoi.lisp -- Tower of Hanoi for the typed Lisp interpreter.
;
;     cat lisp/hanoi.lisp | sim lisp/build/lisp.bin
;     make -C lisp hanoi
;
; Pegs are numbered 0, 1, 2 (shown as A, B, C).  Each line is one move of disk N
; from peg F to peg T.  Default: 5 disks, move the whole stack from peg 0 to peg 2.

(define peg-char (lambda (p)
  (cond ((= p 0) 65)
        ((= p 1) 66)
        (else 67))))

(define print-move (lambda (disk from to)
  (begin
    (putc 77)
    (putc 111)
    (putc 118)
    (putc 101)
    (putc 32)
    (display disk)
    (putc 32)
    (putc (peg-char from))
    (putc 32)
    (putc 45)
    (putc 62)
    (putc 32)
    (putc (peg-char to))
    (putc 10)
    nil)))

(letrec ((hanoi (lambda (n from to spare)
           (cond ((= n 0) nil)
                 (else (begin
                          (hanoi (- n 1) from spare to)
                          (print-move n from to)
                          (hanoi (- n 1) spare to from)))))))
  (hanoi 5 0 2 1))
