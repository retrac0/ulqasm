; tests/eval.lisp -- the `eval` primitive: (eval e) and (eval e env).
;
; Regression suite. `eval` had two latent bugs (both masked because nothing
; exercised it): the argument list `rst` was read after the first inner eval,
; which clobbers it -- so the env argument was taken from garbage and the 1-arg
; form worked only by luck -- and the saved expression / environment were popped
; off the data stack in the wrong order. See lisp/io.s (ev_evalprim).

(test-begin 'eval)

; 1-argument form: evaluate in the global environment.
(assert 'eval-self      (eval 7) 7)
(assert 'eval-arith     (eval (quote (+ 1 2))) 3)
(assert 'eval-nested    (eval (quote (* (+ 1 2) 4))) 12)
(assert 'eval-cons      (eval (quote (cons 1 2))) (cons 1 2))
(assert 'eval-global    (begin (define eval-g 41) (eval (quote (+ eval-g 1)))) 42)

; 2-argument form: evaluate in an explicit association-list environment.
(assert 'eval-env-var   (eval (quote x) (list (cons (quote x) 99))) 99)
(assert 'eval-env-expr  (eval (quote (+ x x)) (list (cons (quote x) 21))) 42)
(assert 'eval-env-empty (eval (quote (+ 1 2)) (quote ())) 3)   ; + still found via genv

; The explicit environment shadows a global of the same name.
(define eval-shadowed 1)
(assert 'eval-env-shadow
  (eval (quote eval-shadowed) (list (cons (quote eval-shadowed) 7)))
  7)

; The expression argument is itself evaluated first (here it is quoted twice, so
; eval sees the datum (quote z) and returns the symbol z).
(assert 'eval-arg-evaluated (eval (quote (quote z))) (quote z))

(test-end 'eval)
