; metacircular.lisp -- the classic McCarthy dynamic meta-evaluator, with its
; own reader (getc) and printer (putc).  A tiny LISP 1.5 read-eval-print loop
; living entirely inside the four-type host Lisp.
;
; Object language: symbols (atoms) and lists ONLY -- no numbers, strings, or
; chars as data.  Special forms / primitives: quote, atom, eq, car, cdr, cons,
; cond, lambda, label.  Scoping is DYNAMIC: a lambda body is evaluated with its
; parameters bound on top of the *caller's* association list (no captured env).
; REPL conveniences on top of the McCarthy core: a persistent (define name e),
; the ' quote shorthand, and ; comments.
;
; Run it (loads the program, then forwards your terminal to ITS reader):
;     cat lisp/metacircular.lisp - | sim lisp/build/lisp.bin
;     make -C lisp metacircular
; Loading echoes one host symbol per (define ...) below; then the object REPL
; takes over.  End input with EOF (Ctrl-D).
;
; ----------------------------------------------------------------------------
; Representation
;   nil / empty list        -> host nil
;   symbol (atom) "foo"      -> a tagged, INTERNED pair (*atom* . (102 111 111))
;   list                     -> ordinary host cons cells of objects
; The tag *atom* is a host symbol; it can never be the car of an object list
; (object elements are tagged atoms, lists, or nil), so (eq? (car x) atom-tag)
; tells a symbol apart from a list.  Interning (the oblist) makes the meta-eq a
; true identity test and lets the environment use eq? lookup -- the classic
; behaviour.  Host string literals spell atom names for free: "car" reads as the
; char-code list (99 97 114), so (intern "car") mints the `car` atom.
; ----------------------------------------------------------------------------

(define atom-tag (quote *atom*))        ; marker in the car of every symbol
(define eof (quote *eof*))              ; the reader's end-of-input sentinel

; puts -- emit a char-code list with putc (a local write-string; no prelude here).
(define puts (lambda (s)
  (cond ((null? s) nil)
        (else (begin (putc (car s)) (puts (cdr s)))))))

; name=? -- structural equality of two char-code lists (codes are immediate, so
; eq? compares them).
(define name=? (lambda (a b)
  (cond ((null? a) (null? b))
        ((null? b) nil)
        ((eq? (car a) (car b)) (name=? (cdr a) (cdr b)))
        (else nil))))

; --- the oblist: intern char-lists into unique symbol objects ---------------
(define oblist nil)
(define oblookup (lambda (chars lst)
  (cond ((null? lst) nil)
        ((name=? chars (cdr (car lst))) (car lst))   ; (cdr atom) is its spelling
        (else (oblookup chars (cdr lst))))))
(define intern (lambda (chars)
  (let ((hit (oblookup chars oblist)))
    (cond (hit hit)
          (else (let ((s (cons atom-tag chars)))
                  (begin (set! oblist (cons s oblist)) s)))))))

; keyword atoms, interned once so the evaluator can dispatch with eq?.
(define s-quote  (intern "quote"))
(define s-atom   (intern "atom"))
(define s-eq     (intern "eq"))
(define s-car    (intern "car"))
(define s-cdr    (intern "cdr"))
(define s-cons   (intern "cons"))
(define s-cond   (intern "cond"))
(define s-lambda (intern "lambda"))
(define s-label  (intern "label"))
(define s-define (intern "define"))
(define s-t      (intern "t"))          ; the canonical truth atom

; chars->obj -- the spelling "nil" is the empty list; anything else is a symbol.
(define chars->obj (lambda (chars)
  (cond ((name=? chars "nil") nil)
        (else (intern chars)))))

; object type predicates
(define obj-atom? (lambda (x)           ; nil or a symbol (i.e. not a list)
  (cond ((null? x) true)
        ((eq? (car x) atom-tag) true)
        (else nil))))
(define obj-sym? (lambda (x)            ; a non-nil symbol
  (cond ((null? x) nil)
        ((eq? (car x) atom-tag) true)
        (else nil))))

(define ->bool (lambda (x) (cond (x s-t) (else nil))))   ; host truth -> object t/nil

; ----------------------------------------------------------------------------
; Reader -- getc with one character of pushback.
; ----------------------------------------------------------------------------
(define pk nil)                         ; pushed-back char, or nil when empty
(define getch (lambda ()
  (cond (pk (let ((c pk)) (begin (set! pk nil) c)))
        (else (getc)))))
(define ungetch (lambda (c) (set! pk c)))

(define ws? (lambda (c)
  (cond ((eq? c #\space) true)
        ((eq? c #\newline) true)
        ((eq? c #\tab) true)
        ((eq? c #\return) true)
        (else nil))))
(define delim? (lambda (c)              ; ends an atom: ws, parens, comment, quote, EOF
  (cond ((eq? c 0) true)
        ((ws? c) true)
        ((eq? c #\() true)
        ((eq? c #\)) true)
        ((eq? c #\;) true)
        ((eq? c #\') true)
        (else nil))))

; skip-ws / skip-line -- consume whitespace and ;-comments; return the next
; significant char (already consumed), or 0 at EOF.
(define skip-line (lambda ()
  (let ((c (getch)))
    (cond ((eq? c 0) 0)
          ((eq? c #\newline) (skip-ws))
          (else (skip-line))))))
(define skip-ws (lambda ()
  (let ((c (getch)))
    (cond ((eq? c 0) 0)
          ((ws? c) (skip-ws))
          ((eq? c #\;) (skip-line))
          (else c)))))

; rd -- read one object.  Returns the eof sentinel at end of input.
(define rd (lambda ()
  (let ((c (skip-ws)))
    (cond ((eq? c 0) eof)
          ((eq? c #\() (rd-list))
          ((eq? c #\)) eof)                            ; stray ) : stop
          ((eq? c #\') (cons s-quote (cons (rd) nil))) ; 'e -> (quote e)
          (else (rd-atom c))))))
(define rd-list (lambda ()
  (let ((c (skip-ws)))
    (cond ((eq? c 0) eof)
          ((eq? c #\)) nil)
          (else (begin (ungetch c) (cons (rd) (rd-list))))))))
(define rd-atom-chars (lambda ()
  (let ((c (getch)))
    (cond ((delim? c) (begin (ungetch c) nil))         ; push the delimiter back
          (else (cons c (rd-atom-chars)))))))
(define rd-atom (lambda (c) (chars->obj (cons c (rd-atom-chars)))))

; ----------------------------------------------------------------------------
; Printer -- putc.
; ----------------------------------------------------------------------------
(define print-seq (lambda (x)           ; x is a non-empty list (a real cons)
  (begin (print-obj (car x))
         (let ((d (cdr x)))
           (cond ((null? d) nil)
                 ((obj-sym? d) (begin (puts " . ") (print-obj d)))  ; dotted pair
                 (else (begin (putc #\space) (print-seq d))))))))
(define print-obj (lambda (x)
  (cond ((null? x) (puts "nil"))
        ((eq? (car x) atom-tag) (puts (cdr x)))
        (else (begin (putc #\() (print-seq x) (putc #\)))))))

; ----------------------------------------------------------------------------
; Evaluator -- classic McCarthy dynamic eval/apply over an assoc-list env `a`.
; ----------------------------------------------------------------------------
(define err (lambda (msg x)
  (begin (puts msg) (print-obj x) (putc #\newline) nil)))

(define m-assoc (lambda (k a)
  (cond ((null? a) nil)
        ((eq? (car (car a)) k) (car a))
        (else (m-assoc k (cdr a))))))
(define m-lookup (lambda (e a)
  (let ((cell (m-assoc e a)))
    (cond (cell (cdr cell))
          (else (err "unbound: " e))))))
(define m-eq (lambda (x y) (eq? x y)))  ; interned atoms / nil -> identity

(define pairlis (lambda (ks vs base)    ; bind params->args on top of base env
  (cond ((null? ks) base)
        (else (cons (cons (car ks) (car vs))
                    (pairlis (cdr ks) (cdr vs) base))))))
(define evlis (lambda (l a)
  (cond ((null? l) nil)
        (else (cons (m-eval (car l) a) (evlis (cdr l) a))))))
(define evcon (lambda (c a)
  (cond ((null? c) nil)
        ((m-eval (car (car c)) a) (m-eval (cadr (car c)) a))
        (else (evcon (cdr c) a)))))

(define m-eval (lambda (e a)
  (cond
    ((obj-atom? e)                                    ; atom: variable / constant
     (cond ((null? e) nil)
           ((eq? e s-t) s-t)
           (else (m-lookup e a))))
    ((obj-sym? (car e))                               ; (op ...) with symbolic op
     (cond ((eq? (car e) s-quote) (cadr e))
           ((eq? (car e) s-atom)  (->bool (obj-atom? (m-eval (cadr e) a))))
           ((eq? (car e) s-eq)    (->bool (m-eq (m-eval (cadr e) a)
                                                (m-eval (caddr e) a))))
           ((eq? (car e) s-cond)  (evcon (cdr e) a))
           ((eq? (car e) s-car)   (car (m-eval (cadr e) a)))
           ((eq? (car e) s-cdr)   (cdr (m-eval (cadr e) a)))
           ((eq? (car e) s-cons)  (cons (m-eval (cadr e) a)
                                        (m-eval (caddr e) a)))
           ((eq? (car e) s-lambda) e)                 ; a function is self-evaluating
           ((eq? (car e) s-label)  e)                 ; (so it can be bound by define)
           (else                                      ; named fn: sub its value, re-eval
            (m-eval (cons (m-lookup (car e) a) (cdr e)) a))))
    ((pair? (car e))                                  ; ((lambda ...) ...) / ((label ...) ...)
     (cond ((eq? (car (car e)) s-lambda)
            (m-eval (caddr (car e))
                    (pairlis (cadr (car e)) (evlis (cdr e) a) a)))
           ((eq? (car (car e)) s-label)
            (m-eval (cons (caddr (car e)) (cdr e))
                    (cons (cons (cadr (car e)) (car e)) a)))
           (else (err "cannot apply: " e))))
    (else (err "cannot apply: " e)))))                ; e.g. (() ...)

; ----------------------------------------------------------------------------
; Driver: read, eval against the threaded global env, print.  `(define n e)` is
; a REPL convenience that extends that env (echoing the name); everything else
; prints its value.  Proper tail call -> runs in constant control-stack space.
; ----------------------------------------------------------------------------
(define define-form? (lambda (e)
  (cond ((obj-sym? e) nil)
        ((null? e) nil)
        ((pair? e) (eq? (car e) s-define))
        (else nil))))
(define driver (lambda (env)
  (let ((e (rd)))
    (cond ((eq? e eof) nil)
          ((define-form? e)
           (let ((val (m-eval (caddr e) env)))
             (begin (print-obj (cadr e)) (putc #\newline)
                    (driver (cons (cons (cadr e) val) env)))))
          (else (begin (print-obj (m-eval e env)) (putc #\newline)
                       (driver env)))))))

(driver nil)
