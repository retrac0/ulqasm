; meta_eval.lisp -- a tiny metacircular evaluator written in the typed Lisp.
;
; Run:
;     cat lisp/meta_eval.lisp | sim lisp/build/lisp.bin
;
; meval interprets a small subset of Lisp: quote, cond, lambda (as a value),
; symbol lookup in an environment alist, and function application. It is
; implemented using only the host's car/cdr/cons/eq/atom/cond -- the same
; building blocks McCarthy's original paper used, adapted to this interpreter.
;
; The demo defines meval and friends, then evaluates several expressions
; through meval and prints the results.

(define begin (lambda (a b) b))

; --- environment helpers ---------------------------------------------------

(define assoc (lambda (key alist)
  (cond ((eq alist nil) nil)
        ((eq (car (car alist)) key) (car alist))
        (t (assoc key (cdr alist))))))

(define pairlis (lambda (keys vals base)
  (cond ((eq keys nil) base)
        (t (cons (cons (car keys) (car vals))
                 (pairlis (cdr keys) (cdr vals) base))))))

; --- evaluate a list of expressions ----------------------------------------

(define mevlist (lambda (exprs env)
  (cond ((eq exprs nil) nil)
        (t (cons (meval (car exprs) env)
                 (mevlist (cdr exprs) env))))))

; --- cond clause walk ------------------------------------------------------

(define mevcon (lambda (clauses env)
  (cond ((eq clauses nil) nil)
        (t (cond ((meval (car (car clauses)) env)
                  (meval (car (cdr (car clauses))) env))
                 (t (mevcon (cdr clauses) env)))))))

; --- apply a meta-function to evaluated arguments --------------------------

(define mapply (lambda (fn vals env)
  (cond ((eq fn (quote eq))
         (cond ((eq (car vals) (car (cdr vals))) (quote t))
               (t nil)))
        ((eq fn (quote cons))
         (cons (car vals) (car (cdr vals))))
        ((atom fn) fn)
        ((eq (car fn) (quote lambda))
         (meval (car (cdr (cdr fn)))
                (pairlis (car (cdr fn)) vals env)))
        (t fn))))

; --- the metacircular evaluator --------------------------------------------

(define meval (lambda (exp env)
  (cond ((atom exp)
         (cond ((assoc exp env)
                (cdr (assoc exp env)))
               (t exp)))
        ((eq (car exp) (quote quote))
         (car (cdr exp)))
        ((eq (car exp) (quote lambda))
         exp)
        ((eq (car exp) (quote cond))
         (mevcon (cdr exp) env))
        (t (mapply (meval (car exp) env)
                   (mevlist (cdr exp) env)
                   env)))))

; --- demo expressions ------------------------------------------------------
; Pass quoted S-expressions so the host REPL does not strip quote / lambda
; before meval sees them.

(meval '(quote (a b c)) '())
(meval '((lambda (x) x) 42) '())
(meval '((lambda (x y) (cons x y)) 3 4) '())
(meval '((lambda (n) (cond ((eq n 0) (quote done))
                          (t (quote more))))
         0)
       '())
(meval '((lambda (n) (cond ((eq n 0) (quote done))
                          (t (quote more))))
         1)
       '())
(meval '((lambda (f x) (f (f x)))
         (lambda (n) (cons n n))
         7)
       '())
(meval 'x (cons (cons (quote x) 99) nil))
(meval '((lambda (x y) (cons x y)) x y)
       (cons (cons (quote x) 3) (cons (cons (quote y) 4) nil)))
