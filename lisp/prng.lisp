; prng.lisp -- linear congruential PRNG and ASCII histogram for the typed Lisp
; interpreter.
;
;     cat lisp/prng.lisp | sim lisp/build/lisp.bin
;     make -C lisp prng
;
; next = (a * seed + c) mod m, then bucket = seed mod bins.  Counts are kept in a
; proper list of length bins; bars scale to the largest bucket.  Arithmetic wraps
; at 30 bits like all fixnum ops.
;
; Labels are emitted with string literals via write-string; the bare REPL does
; not load the prelude, so the demo defines write-string itself.

(define write-string (lambda (s)
  (cond ((null? s) nil)
        (else (begin (putc (car s)) (write-string (cdr s)))))))

(define bins 16)

(define samples 512)

(define bar-max 24)

; ANSI C / Numerical Recipes style LCG (modulus fits comfortably in fixnums).
(define lcg-a 1664525)

(define lcg-c 1013904223)

(define lcg-m 65536)

(define list-tail (lambda (l n)
  (cond ((= n 0) l)
        ((null? l) nil)
        (else (list-tail (cdr l) (- n 1))))))

(define list-ref (lambda (l n) (car (list-tail l n))))

(define zeros (lambda (n)
  (cond ((= n 0) nil)
        (else (cons 0 (zeros (- n 1)))))))

(define inc-at (lambda (l i)
  (cond ((= i 0) (cons (+ (car l) 1) (cdr l)))
        (else (cons (car l) (inc-at (cdr l) (- i 1)))))))

(define max2 (lambda (a b) (if (> a b) a b)))

(define max-list (lambda (l)
  (cond ((null? (cdr l)) (car l))
        (else (max2 (car l) (max-list (cdr l)))))))

(define next-seed (lambda (s)
  (let ((n (mod (+ (* s lcg-a) lcg-c) lcg-m)))
    (cond ((< n 0) (+ n lcg-m))
          (else n)))))

(define bucket (lambda (s)
  (let ((b (mod s bins)))
    (cond ((< b 0) (+ b bins))
          (else b)))))

(define put-stars (lambda (n)
  (cond ((= n 0) nil)
        (else (begin (putc #\*) (put-stars (- n 1)))))))

(define bar-len (lambda (count peak)
  (cond ((= peak 0) 0)
        (else (/ (* count bar-max) peak)))))

(define print-row (lambda (i count peak)
  (begin
    (display i)
    (write-string ": ")
    (put-stars (bar-len count peak))
    (putc #\newline)
    nil)))

(define print-hist (lambda (i counts peak)
  (cond ((= i bins) nil)
        (else (begin
                (print-row i (list-ref counts i) peak)
                (print-hist (+ i 1) counts peak))))))

(letrec ((sample (lambda (n seed counts)
           (cond ((= n 0) counts)
                 (else (sample (- n 1)
                               (next-seed seed)
                               (inc-at counts (bucket seed))))))))
  (let ((counts (sample samples 1 (zeros bins))))
    (begin
      (write-string "LCG hist")
      (putc #\newline)
      (print-hist 0 counts (max-list counts)))))
