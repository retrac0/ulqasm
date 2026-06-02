; meta_eval.lisp -- metacircular evaluator demo for the typed Lisp.
;
; meval interprets quote, lambda-as-data, and symbols over an explicit env.

(define assoc (lambda (key alist)
  (cond ((null? alist) nil)
        ((eq? (car (car alist)) key) (car alist))
        (else (assoc key (cdr alist))))))

(define meval (lambda (exp env)
  (cond ((pair? exp)
         (cond ((eq? (car exp) (quote quote))
                (car (cdr exp)))
               ((eq? (car exp) (quote lambda))
                exp)
               (else exp)))
        (else (cond ((assoc exp env)
                     (cdr (assoc exp env)))
                    (else exp))))))

(meval (quote (quote (a b c))) (quote nil))
(meval (quote (lambda (x) x)) (quote nil))
(meval (quote x) (cons (cons (quote x) 99) nil))
