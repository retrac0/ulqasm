; lisp/apply.s -- function application for closures (lambda values).
;
; Two entries share the closure-destructuring and error paths:
;   * tail_apply -- used by the evaluator for a combination in tail position.
;     Binds the parameters, sets cenv/ex to the closure's env/body, and
;     `jmp eval_loop` WITHOUT a new frame: this is what makes calls proper tail
;     calls. Must be reached from inside an eval frame (ev_apply / ev_applyprim).
;   * apply -- a returning subroutine (binds, `call eval`s the body, `rets`).
;     Used where the result must come back to the caller rather than become the
;     caller's own value -- currently only `shift` invoking its proc.
;
; A closure is (lambda env params body); `params` is a list (fixed arity) or a
; single symbol (rest parameter). A continuation is (continuation): applying it
; delivers its argument as the value of the pending `shift`.

; --- tail_apply: bind fn/argl, then jump into the loop on the closure body ----
tail_apply:
    bcons fn, tap_fn
    jmp ap_err
tap_fn:
    arg1, fn, zero
    call car
    beq rv, sym_cont, tap_cont
    bne rv, sym_lambda, ap_err
    arg1, fn, zero
    call cadddr
    bz rv, ap_err
    ex, rv, zero                   ; ex = body  (a GC root; survives the conses)
    arg1, fn, zero
    call caddr
    pks, rv, zero
    arg1, fn, zero
    call cadr
    pbase, rv, zero
    bcons pks, tap_fixed
    arg1, pks, zero                ; rest parameter: bind the whole arg list
    arg2, argl, zero
    call cons
    arg1, rv, zero
    arg2, pbase, zero
    call cons
    jmp tap_go
tap_fixed:
    pvs, argl, zero
    call pairlis
    bnz pks, ap_arity
    bnz pvs, ap_arity
tap_go:
    cenv, rv, zero                 ; enter the closure environment
    jmp eval_loop                  ; TAIL: evaluate the body, no new frame
tap_cont:
    arg1, argl, zero
    call car
    shift_rv, rv, zero
    k_invoked, one, zero
    rv, shift_rv, zero
    jmp eval_return

; --- apply: returning application (binds, evaluates body, returns) ------------
apply:
    enter
    bcons fn, ap_fn
    jmp ap_err
ap_fn:
    arg1, fn, zero
    call car
    beq rv, sym_cont, ap_cont
    bne rv, sym_lambda, ap_err
    arg1, fn, zero
    call cadddr
    bz rv, ap_err
    ex, rv, zero
    arg1, fn, zero
    call caddr
    pks, rv, zero
    arg1, fn, zero
    call cadr
    pbase, rv, zero
    bcons pks, ap_fixed
    arg1, pks, zero
    arg2, argl, zero
    call cons
    arg1, rv, zero
    arg2, pbase, zero
    call cons
    jmp ap_go
ap_fixed:
    pvs, argl, zero
    call pairlis
    bnz pks, ap_arity
    bnz pvs, ap_arity
ap_go:
    cenv, rv, zero
    call eval
    rets
ap_cont:
    arg1, argl, zero
    call car
    shift_rv, rv, zero
    k_invoked, one, zero
    rv, shift_rv, zero
    rets

; --- shared error exits (used by both entries) -------------------------------
ap_arity:
    set pptr, [str_err_arity]
    jmp raise
ap_err:
    set pptr, [str_err_fn]
    jmp raise
