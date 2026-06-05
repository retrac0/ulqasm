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
; machine): the fixed-point multiply is inlined as (fx/ (fx* a b) 4096) rather than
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
  (cond ((fx= n maxiter) 64)        ; '@' -- in the set
        ((fx< n 3) 32)              ; ' '
        ((fx< n 5) 46)              ; '.'
        ((fx< n 8) 58)              ; ':'
        ((fx< n 11) 45)             ; '-'
        ((fx< n 14) 61)             ; '='
        ((fx< n 18) 43)             ; '+'
        (else 37))))              ; '%'

; Pixel -> complex-plane coordinate (scaled).  View: x in [-2.5, 1.0],
; y in [-1.15, 1.15], over 70 columns x 32 rows.
(define cxat (lambda (col) (fx+ -10240 (fx/ (fx* col 14336) (fx- xres 1)))))
(define cyat (lambda (row) (fx+ -4710  (fx/ (fx* row 9420)  (fx- yres 1)))))

; Escape-time helpers (mutual recursion via set!).
(define iter (lambda (zx zy cx cy n) n))

(define step (lambda (zx zy cx cy n zx2 zy2)
  (cond ((fx< 16384 (fx+ zx2 zy2)) n)
        (else (iter (fx+ (fx- zx2 zy2) cx)
                 (fx+ (fx/ (fx* 2 (fx* zx zy)) 4096) cy)
                 cx cy (fx+ n 1))))))

(begin (set! iter (lambda (zx zy cx cy n)
  (cond ((fx= n maxiter) n)
        (else (step zx zy cx cy n
                 (fx/ (fx* zx zx) 4096)
                 (fx/ (fx* zy zy) 4096))))))
  nil)

; Draw one row left to right, then a newline.
(define drawcol (lambda (col cy)
  (cond ((fx= col xres) (putc 10))       ; newline
        (else (begin (putc (shade (iter 0 0 (cxat col) cy 0)))
                  (drawcol (fx+ col 1) cy))))))

; Draw every row top to bottom.
(define drawrow (lambda (row)
  (cond ((fx= row yres) nil)
        (else (begin (drawcol 0 (cyat row))
                  (drawrow (fx+ row 1)))))))

(drawrow 0)
