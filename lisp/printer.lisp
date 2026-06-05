; printer.lisp -- write a host object as a char list (write-to-string) or emit
; it to the UART (lp-write), reproducing the assembly printer (lisp/printer.s).
;
;   nil       -> "nil"
;   fixnum    -> signed decimal (number->string)
;   symbol    -> its name (symbol->chars)
;   cons      -> "(elem ...)", with " . " before an improper tail
;
; write and display are identical here: a "string" is just a list of fixnums, so
; there is no separate string type to quote -- exactly as the asm ev_write maps
; both write and display to print_obj.
;
; The source stays inside the Step-4 bootstrap subset (fixnum char codes only).

(define pr-nil-name (cons 110 (cons 105 (cons 108 nil))))   ; "nil"

; pr-obj: the char-list rendering of x, followed by tail.  Threading the tail
; through (a difference list) keeps the whole walk O(output length) rather than
; quadratic in append.
(define pr-obj (lambda (x tail)
  (cond ((null? x) (append2 pr-nil-name tail))
        ((number? x) (append2 (number->chars x) tail))      ; fixnum or bignum
        ((pair? x) (cons 40 (pr-seq x (cons 41 tail))))     ; ( ... )
        (else (append2 (symbol->chars x) tail)))))          ; symbol

; pr-seq: render the elements of cons x as "elem ...", then tail; a non-nil,
; non-pair cdr is an improper tail printed after " . ".
(define pr-seq (lambda (x tail)
  (let ((d (cdr x)))
    (cond ((null? d) (pr-obj (car x) tail))
          ((pair? d) (pr-obj (car x) (cons 32 (pr-seq d tail))))
          (else (pr-obj (car x)
                        (cons 32 (cons 46 (cons 32 (pr-obj d tail))))))))))

(define write-to-string (lambda (x) (pr-obj x nil)))
(define display-to-string write-to-string)

; lp-write / lp-display: emit to the UART.  These are the eventual replacements
; for the asm write/display once Step 4 routes the REPL through Lisp.
; --- imperative, budget/depth-guarded printer (used by the REPL) ------------
; The interactive REPL can be handed any value -- including a closure or a cyclic
; structure -- so lp-write emits directly with putc under a node budget and a
; depth cap, eliding the excess as "...", mirroring print_obj's PRINT_BUDGET /
; PRINT_DEPTH_MAX guards. Emitting straight to putc (never consing) means it
; cannot exhaust the heap, unlike write-to-string above -- which is left
; unguarded because a difference list cannot be budgeted safely (its tail is
; built before the head is charged) and it only ever renders small test data.
(define pr-dots (cons 46 (cons 46 (cons 46 nil))))   ; "..."
(define pr-left 0)         ; remaining node budget
(define pr-depth 0)        ; current nesting depth

(define emit-obj (lambda (x)
  (cond ((< pr-left 1) (write-string pr-dots))
        ((> pr-depth 64) (write-string pr-dots))
        (else (begin (set! pr-left (- pr-left 1))
                     (set! pr-depth (+ pr-depth 1))
                     (emit-dispatch x)
                     (set! pr-depth (- pr-depth 1)))))))
(define emit-dispatch (lambda (x)
  (cond ((null? x) (write-string pr-nil-name))
        ((number? x) (write-string (number->chars x)))      ; fixnum or bignum
        ((pair? x) (begin (putc 40) (emit-seq x) (putc 41)))
        (else (write-string (symbol->chars x))))))
(define emit-seq (lambda (x)
  (begin (emit-obj (car x)) (emit-seq-rest (cdr x)))))
(define emit-seq-rest (lambda (d)
  (cond ((null? d) nil)
        ((< pr-left 1) (begin (putc 32) (write-string pr-dots)))
        ((pair? d) (begin (putc 32) (emit-seq d)))
        (else (begin (putc 32) (putc 46) (putc 32) (emit-obj d))))))

(define lp-write (lambda (x)
  (begin (set! pr-left 1024) (set! pr-depth 0) (emit-obj x))))
(define lp-display lp-write)

; repl: the Lisp read-eval-print loop. Once (use-lisp-reader) flips repl_loop
; (repl.s) over to it, this reads, evaluates, and prints (via lp-write) every
; remaining top-level form, looping in constant stack via its tail call and
; returning only at end of input. It deliberately does NOT catch errors: a raised
; exception unwinds to the asm repl_loop trampoline, which re-enters (repl) to
; resume with the next form -- matching the old asm REPL's recover-and-continue.
(define repl (lambda ()
  (let ((form (read)))
    (cond ((eof-object? form) nil)
          (else (begin (lp-write (eval form)) (putc 10) (repl)))))))

nil
