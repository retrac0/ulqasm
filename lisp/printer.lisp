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
        ((number? x) (append2 (number->string x) tail))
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
(define lp-write (lambda (x) (write-string (write-to-string x))))
(define lp-display lp-write)

nil
