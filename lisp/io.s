; lisp/io.s -- putc, getc, write, eval.

ev_putc:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    sub pchr, rv, fixtag
    call putc
    rv, zero, zero
    ev_rets

ev_getc:
    call getc
    tag_fixnum rv, pchr
    ev_rets

ev_write:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    pox, rv, zero
    call print_obj
    rv, zero, zero
    ev_rets

; (eval e [env]) -- evaluate e (the value of the first argument) in env, or in
; the global environment when env is omitted. `eval` (the loop) only callee-
; saves cenv, so the original argument list `rst` is clobbered by the first
; inner eval; we therefore stash the argument tail (cdr rst) on dstk up front.
; The caller's cenv is saved first and restored last; the stashed values stay
; on dstk across the inner evals so a collection cannot strand them.
ev_evalprim:
    push dstk, cenv                ; [old_cenv]  save the caller's environment
    arg1, rst, zero
    call cdr                       ; rest = (env-form ...) or nil
    push dstk, rv                  ; [old_cenv, rest]  (rst is about to be lost)
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval                      ; e = value of the first argument (in cenv)
    pop dstk, ex                   ; ex = rest     [old_cenv]
    push dstk, rv                  ; [old_cenv, e]  stash the datum
    bz ex, ev_eval_genv            ; no env argument -> use the globals
    arg1, ex, zero
    call car                       ; env-form
    ex, rv, zero
    call eval                      ; env = value of the second argument (in cenv)
    pop dstk, ex                   ; ex = e        [old_cenv]
    cenv, rv, zero                 ; switch to the requested environment
    jmp ev_eval_go
ev_eval_genv:
    pop dstk, ex                   ; ex = e        [old_cenv]
    cenv, genv, zero
ev_eval_go:
    call eval                      ; evaluate the datum in the chosen environment
    pop dstk, cenv                 ; restore the caller's environment
    ev_rets
