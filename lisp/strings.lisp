; strings.lisp -- strings as a first-class, INTERNED datatype.
;
; A string is a tagged cons   (*string* . (c0 c1 ... cn))   whose cdr is a list
; of fixnum character codes.  The *string* head is what distinguishes it from an
; ordinary list, so the printer can render it as "..." and string? can recognise
; it; the characters themselves stay bare fixnums (no per-char box).
;
; Strings are INTERNED: equal string literals share one cons, so (eq? "a" "a") is
; true -- mirroring symbol interning, but kept entirely in Lisp via a global
; table rather than the asm symbol arena.  The reader (reader.lisp rdr-string)
; routes every "..." literal through intern-string.
;
; Loaded after numerics.lisp and under the asm reader, so -- like the prelude --
; it stays in the bootstrap subset: character codes are written as fixnums
; (34 = '"', 92 = '\') rather than #\ literals, and there are no "..." literals.

(define string-tag (quote *string*))
(define string? (lambda (x) (and (pair? x) (eq? (car x) string-tag))))
(define string-chars (lambda (s) (cdr s)))            ; the raw char-code list
(define string->list (lambda (s) (cdr s)))
(define string-length (lambda (s) (length (cdr s))))
(define string-ref (lambda (s k) (list-ref (cdr s) k)))

; ---- interning ------------------------------------------------------------
(define string-table nil)                              ; list of interned strings
(define string-table-find (lambda (cs tbl)
  (cond ((null? tbl) nil)
        ((equal? (cdr (car tbl)) cs) (car tbl))
        (else (string-table-find cs (cdr tbl))))))
(define intern-string (lambda (cs)                     ; cs is a char-code list
  (let ((hit (string-table-find cs string-table)))
    (cond (hit hit)
          (else (let ((s (cons string-tag cs)))
                  (begin (set! string-table (cons s string-table)) s)))))))
(define list->string (lambda (cs) (intern-string cs)))

; ---- comparison / construction -------------------------------------------
(define string=? (lambda (a b)
  (cond ((eq? a b) true)                               ; interned fast path
        (else (equal? (cdr a) (cdr b))))))
(define string-append-chars (lambda (args)
  (cond ((null? args) nil)
        (else (append (cdr (car args)) (string-append-chars (cdr args)))))))
(define string-append (lambda args (intern-string (string-append-chars args))))

; ---- output ---------------------------------------------------------------
; write-string accepts a tagged string OR a bare char list (the latter is what
; number->chars / the printer's name constants produce), emitting the chars raw.
(define write-chars (lambda (cs)
  (cond ((null? cs) nil)
        (else (begin (putc (car cs)) (write-chars (cdr cs)))))))
(define write-string (lambda (s)
  (write-chars (cond ((string? s) (cdr s)) (else s)))))

nil
