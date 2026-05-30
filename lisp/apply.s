; lisp/apply.s -- function application (lambda values).

; apply: (lambda env params body); params may be a list or a rest symbol.
apply:
    enter
    bcons fn, ap_fn
    jmp ap_err
ap_fn:
    arg1, fn, zero
    call car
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
    push dstk, cenv
    cenv, rv, zero
    call eval
    pop dstk, cenv
    rets
ap_arity:
    set pptr, [str_err_arity]
    jmp raise
ap_err:
    set pptr, [str_err_fn]
    jmp raise
