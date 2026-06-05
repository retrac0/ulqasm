; reader.lisp -- a Lisp s-expression reader that produces HOST objects (the same
; interned symbols, fixnums and cons cells the assembly reader builds), drawing
; characters from the shared line buffer via the lisp/primio.s bridges
; (peek-char / read-char / read-line!).  Sharing that buffer is the whole point:
; a getc-based reader would fight the REPL for the raw byte stream, but this one
; advances the very cursor the REPL uses, so (read) and the REPL interleave.
;
; A second backend, read-from-string, draws from an in-memory char list instead;
; it backs the hermetic parity tests in tests/read.lisp (and never touches the
; live cursor or srcend).
;
; This reproduces the assembly reader (lisp/reader.s): lists, dotted pairs,
; ' quote, ; comments, multi-line spanning with the empty-line-terminates-a-list
; rule, signed decimal fixnums, symbols (the name "nil" -> the empty list),
; "..." strings (-> (quote (code ...))), #\ char literals (single and named),
; #x / #X hex, and #; datum comments.  Characters are fixnums -- no char<->int.
;
; The source stays inside the Step-4 bootstrap subset: only fixnum char codes,
; no #\ literals, string literals, named chars, or dotted pairs of its own.

; --- character codes, named for readability ---------------------------------
(define rc-newline 10)
(define rc-space 32)
(define rc-dquote 34)      ; "
(define rc-hash 35)        ; #
(define rc-squote 39)      ; '
(define rc-lparen 40)      ; (
(define rc-rparen 41)      ; )
(define rc-dot 46)         ; .
(define rc-semi 59)        ; ;
(define rc-bslash 92)      ; backslash
(define rc-lx 120)         ; x
(define rc-ux 88)          ; X

; The end-of-input object: the same interned *eof* the bridges return, so
; eof-object? recognises it whichever backend produced it.
(define rdr-eof-obj (quote *eof*))

; --- input source indirection -----------------------------------------------
; Every character the reader consumes flows through these three operations.
; rdr-use-string selects the backend: nil = the live shared line buffer
; (peek-char/read-char/read-line!), non-nil = the in-memory string backend.
(define rdr-use-string nil)

(define rdr-peek (lambda ()
  (cond (rdr-use-string (rds-peek))
        (else (peek-char)))))
(define rdr-getc (lambda ()
  (cond (rdr-use-string (rds-getc))
        (else (read-char)))))
(define rdr-refill (lambda ()
  (cond (rdr-use-string (rds-refill))
        (else (read-line!)))))

; --- string backend ---------------------------------------------------------
; rds-line is the current line's remaining char codes; rds-rest the lines not
; yet reached; rds-done latches at end of input.  peek/getc yield 0 at the end
; of the current line (as the live primitives do); refill advances a line,
; returning its length, or the eof object once input is spent.
(define rds-line nil)
(define rds-rest nil)
(define rds-done nil)

(define rds-peek (lambda ()
  (cond ((null? rds-line) 0)
        (else (car rds-line)))))
(define rds-getc (lambda ()
  (cond ((null? rds-line) 0)
        (else (let ((c (car rds-line)))
                (begin (set! rds-line (cdr rds-line)) c))))))
(define rds-refill (lambda ()
  (cond (rds-done rdr-eof-obj)
        ((null? rds-rest) (begin (set! rds-done true) rdr-eof-obj))
        (else (begin (set! rds-line (car rds-rest))
                     (set! rds-rest (cdr rds-rest))
                     (length rds-line))))))

; Split a char list into lines on newline (dropped, as readline drops the LF);
; always yields at least one (possibly empty) line.
(define rds-split (lambda (cs)
  (cond ((null? cs) (cons nil nil))
        (else (rds-split-go cs nil)))))
(define rds-split-go (lambda (cs cur)     ; cur = current line so far, reversed
  (cond ((null? cs) (cons (reverse cur) nil))
        ((= (car cs) rc-newline) (cons (reverse cur) (rds-split-go (cdr cs) nil)))
        (else (rds-split-go (cdr cs) (cons (car cs) cur))))))

; --- whitespace, comments and line spanning ---------------------------------
; rdr-skip: peek the next significant character, crossing spaces, ; comments and
; line boundaries.  Returns that char (NOT consumed), or the eof object at end
; of input.  When in-list is true an empty continuation line also yields the eof
; object, so an unclosed list raises promptly -- the nextns_list rule.
(define rdr-skip (lambda (in-list)
  (let ((c (rdr-peek)))
    (cond ((= c 0) (rdr-cross in-list))
          ((= c rc-space) (begin (rdr-getc) (rdr-skip in-list)))
          ((= c rc-semi) (begin (rdr-drop-line) (rdr-cross in-list)))
          (else c)))))

(define rdr-drop-line (lambda ()          ; consume the rest of the current line
  (cond ((= (rdr-peek) 0) nil)
        (else (begin (rdr-getc) (rdr-drop-line))))))

(define rdr-cross (lambda (in-list)       ; at end of line: refill, keep skipping
  (let ((r (rdr-refill)))
    (cond ((eof-object? r) r)
          ((and in-list (= r 0)) rdr-eof-obj)
          (else (rdr-skip in-list))))))

; rdr-delim?: characters that terminate an atom / hex token (matches read_atom).
(define rdr-delim? (lambda (c)
  (or (= c 0) (= c rc-space) (= c rc-lparen) (= c rc-rparen)
      (= c rc-squote) (= c rc-semi) (= c rc-dot))))

(define rdr-err (lambda (sym) (raise sym)))

; --- the reader -------------------------------------------------------------
(define rdr-expr (lambda ()
  (let ((c (rdr-skip nil)))
    (cond ((eof-object? c) c)
          ((= c rc-lparen) (begin (rdr-getc) (rdr-list)))
          ((= c rc-rparen) (begin (rdr-getc) (rdr-err (quote unexpected-rparen))))
          ((= c rc-squote) (begin (rdr-getc) (rdr-quote)))
          ((= c rc-hash) (begin (rdr-getc) (rdr-sharp)))
          ((= c rc-dquote) (begin (rdr-getc) (rdr-string)))
          (else (rdr-atom))))))

(define rdr-quote (lambda ()              ; ' already consumed
  (cons (quote quote) (cons (rdr-expr) nil))))

(define rdr-list (lambda ()               ; ( already consumed
  (let ((c (rdr-skip true)))
    (cond ((eof-object? c) (rdr-err (quote unclosed-list)))
          ((= c rc-rparen) (begin (rdr-getc) nil))
          (else (let ((head (rdr-expr))) (cons head (rdr-list-rest))))))))

(define rdr-list-rest (lambda ()          ; after at least one element
  (let ((c (rdr-skip true)))
    (cond ((eof-object? c) (rdr-err (quote unclosed-list)))
          ((= c rc-rparen) (begin (rdr-getc) nil))
          ((= c rc-dot) (rdr-dot))
          (else (let ((head (rdr-expr))) (cons head (rdr-list-rest))))))))

(define rdr-dot (lambda ()                ; '.' separator seen, not yet consumed
  (begin (rdr-getc)
         (let ((tail (rdr-expr)))
           (let ((c (rdr-skip true)))
             (cond ((eof-object? c) (rdr-err (quote unclosed-list)))
                   ((= c rc-rparen) (begin (rdr-getc) tail))
                   (else (rdr-err (quote bad-dotted-list)))))))))

; rdr-atom: collect a token, then decide number vs symbol exactly as read_atom
; does -- string->number (decimal) recognises an optional leading '-' followed by
; digits; everything else interns as a symbol, with the name "nil" -> ().
(define rdr-atom (lambda ()
  (let ((cs (rdr-atom-chars)))
    (cond ((null? cs) (rdr-err (quote empty-token)))
          (else (let ((n (string->number cs)))
                  ; A fixnum is an immediate and self-evaluates; a bignum is a
                  ; (*bignum* ...) cons, so -- like a string literal -- it must be
                  ; quoted or it would be evaluated as a combination.
                  (cond ((null? n) (rdr-name cs))
                        ((pair? n) (cons (quote quote) (cons n nil)))
                        (else n))))))))

(define rdr-atom-chars (lambda ()
  (let ((c (rdr-peek)))
    (cond ((rdr-delim? c) nil)
          (else (begin (rdr-getc) (cons c (rdr-atom-chars))))))))

(define rdr-nil-name (cons 110 (cons 105 (cons 108 nil))))   ; "nil"
(define rdr-name (lambda (cs)
  (cond ((equal? cs rdr-nil-name) nil)
        (else (chars->symbol cs)))))

; --- # syntax ---------------------------------------------------------------
; rdr-sharp peeks the character IMMEDIATELY after '#' -- it must not skip
; whitespace or comments, or "#;" (datum comment) would be swallowed as a ';'
; line comment.  (The asm re_sharp calls nextns and so has exactly that latent
; bug, leaving its re_sharp_scom unreachable; nothing relies on it, so the Lisp
; reader makes #; work as the real R7RS datum comment.)
(define rdr-sharp (lambda ()              ; # already consumed
  (let ((c (rdr-peek)))
    (cond ((= c rc-semi) (begin (rdr-getc) (rdr-datum-comment)))
          ((= c rc-bslash) (begin (rdr-getc) (rdr-char)))
          ((= c rc-lx) (begin (rdr-getc) (rdr-hex)))
          ((= c rc-ux) (begin (rdr-getc) (rdr-hex)))
          (else (rdr-err (quote bad-sharp)))))))

(define rdr-datum-comment (lambda ()      ; #; -- discard one datum, read the next
  (begin (rdr-expr) (rdr-expr))))

(define rdr-letter? (lambda (c)
  (or (and (>= c 65) (<= c 90))           ; A-Z
      (and (>= c 97) (<= c 122)))))       ; a-z

(define rdr-char (lambda ()               ; #\ consumed; read the char literal
  (let ((c (rdr-getc)))
    (cond ((= c 0) (rdr-err (quote bad-char)))
          ((rdr-letter? c)
           (cond ((rdr-letter? (rdr-peek)) (rdr-char-named c))
                 (else c)))
          (else c)))))

(define rdr-letters (lambda ()            ; consume a run of letters
  (let ((c (rdr-peek)))
    (cond ((rdr-letter? c) (begin (rdr-getc) (cons c (rdr-letters))))
          (else nil)))))
(define rdr-char-named (lambda (c0)
  (rdr-char-code (chars->symbol (cons c0 (rdr-letters))))))
(define rdr-char-code (lambda (s)         ; named-char table (char_name in asm)
  (cond ((eq? s (quote space)) 32)
        ((eq? s (quote newline)) 10)
        ((eq? s (quote tab)) 9)
        ((eq? s (quote return)) 13)
        ((eq? s (quote null)) 0)
        ((eq? s (quote delete)) 127)
        ((eq? s (quote escape)) 27)
        ((eq? s (quote backspace)) 8)
        ((eq? s (quote alarm)) 7)
        (else (rdr-err (quote bad-char))))))

(define rdr-hex (lambda ()                ; #x / #X consumed
  (let ((cs (rdr-atom-chars)))
    (let ((n (string->number cs 16)))
      (cond ((null? n) (rdr-err (quote bad-sharp)))
            (else n))))))

; --- "..." strings ----------------------------------------------------------
; A string reads as (quote (code ...)) -- a self-evaluating list of fixnum chars,
; mirroring re_string -- so it can sit in operand position unquoted.
(define rdr-string (lambda ()             ; opening " consumed
  (cons (quote quote) (cons (rdr-string-chars) nil))))

(define rdr-string-chars (lambda ()
  (let ((c (rdr-peek)))
    (cond ((= c 0) (rdr-err (quote unterminated-string)))
          ((= c rc-dquote) (begin (rdr-getc) nil))
          ((= c rc-bslash)
           (begin (rdr-getc)
                  (let ((e (rdr-string-escape))) (cons e (rdr-string-chars)))))
          (else (begin (rdr-getc) (cons c (rdr-string-chars))))))))

(define rdr-string-escape (lambda ()      ; backslash consumed
  (let ((c (rdr-getc)))
    (cond ((= c 0) (rdr-err (quote unterminated-string)))
          ((= c 110) 10)                  ; \n
          ((= c 116) 9)                   ; \t
          ((= c 114) 13)                  ; \r
          ((= c 48) 0)                    ; \0
          (else c)))))                    ; \" \\ and any other: literal

; --- entry points -----------------------------------------------------------
; read: one form from the live shared cursor; the eof object at end of input.
(define read (lambda ()
  (begin (set! rdr-use-string nil) (rdr-expr))))

; read-from-string: one form from an in-memory char list (cs).  Resets the
; string backend, reads, and restores the live backend.
(define read-from-string (lambda (cs)
  (begin (set! rds-rest (rds-split cs))
         (set! rds-done nil)
         (rds-refill)
         (set! rdr-use-string true)
         (let ((v (rdr-expr)))
           (begin (set! rdr-use-string nil) v)))))

nil
