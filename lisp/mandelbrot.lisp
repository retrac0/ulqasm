; mandelbrot.lisp -- render the Mandelbrot set as ASCII art on the typed Lisp
; interpreter in lisp/.  Pipe it into the interpreter:
;
;     cat lisp/mandelbrot.lisp | sim lisp/build/lisp.bin
;
; The interpreter has only 30-bit signed fixnums, so everything is done in
; fixed point with scale S = 4096 (a value v represents the real number v/S).
; The escape-time loop is z <- z^2 + c, counting iterations until |z|^2 > 4 or
; the iteration cap is reached.  Output is drawn one character at a time with
; `putc`, using the bare ASCII codes (64 = '@', 32 = space, ...) for the glyphs.
;
; Performance notes (this is an interpreted Lisp on a simulated one-instruction
; machine): the fixed-point multiply is inlined as (/ (* a b) 4096) rather than
; called.  step/iter are defined before the render loop; iter is installed with
; set! so mutual recursion works with lexical closures.  Each (define ...) echoes
; its name; the picture follows the echoes.
;
; Written in the BOOTSTRAP reader subset (fixnum char codes, no #\ literals), so
; it loads directly under the asm reader -- no Lisp reader needed.

; Evaluate A (for its side effects) then B, returning B.  Argument evaluation
; is left-to-right, so this is our sequencing primitive.
(define begin (lambda (a b) b))

; Iteration cap.  Higher = more boundary detail, but slower.
(define maxiter 128)

(define xres 120)

(define yres 50)

; Map an escape count to a shading glyph's ASCII code (denser = closer to the
; set); the code passes straight to putc.
(define shade (lambda (n)
  (cond ((= n maxiter) 64)        ; '@' -- in the set
        ((< n 3) 32)              ; ' '
        ((< n 5) 46)              ; '.'
        ((< n 8) 58)              ; ':'
        ((< n 11) 45)             ; '-'
        ((< n 14) 61)             ; '='
        ((< n 18) 43)             ; '+'
        (else 37))))              ; '%'

; Pixel -> complex-plane coordinate (scaled).  View: x in [-2.5, 1.0],
; y in [-1.15, 1.15], over 70 columns x 32 rows.
(define cxat (lambda (col) (+ -10240 (/ (* col 14336) (- xres 1)))))
(define cyat (lambda (row) (+ -4710  (/ (* row 9420)  (- yres 1)))))

; Escape-time helpers (mutual recursion via set!).
(define iter (lambda (zx zy cx cy n) n))

(define step (lambda (zx zy cx cy n zx2 zy2)
  (cond ((< 16384 (+ zx2 zy2)) n)
        (else (iter (+ (- zx2 zy2) cx)
                 (+ (/ (* 2 (* zx zy)) 4096) cy)
                 cx cy (+ n 1))))))

(begin (set! iter (lambda (zx zy cx cy n)
  (cond ((= n maxiter) n)
        (else (step zx zy cx cy n
                 (/ (* zx zx) 4096)
                 (/ (* zy zy) 4096))))))
  nil)

; Draw one row left to right, then a newline.
(define drawcol (lambda (col cy)
  (cond ((= col xres) (putc 10))       ; newline
        (else (begin (putc (shade (iter 0 0 (cxat col) cy 0)))
                  (drawcol (+ col 1) cy))))))

; Draw every row top to bottom.
(define drawrow (lambda (row)
  (cond ((= row yres) nil)
        (else (begin (drawcol 0 (cyat row))
                  (drawrow (+ row 1)))))))

(drawrow 0)