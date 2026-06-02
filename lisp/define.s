; lisp/define.s -- define, lambda, closure construction.

; closure_build: pbase=env, pks=params, ex=body expr; rv = (lambda env params body).
closure_build:
    enter
    push dstk, pks
    arg2, zero, zero
    arg1, ex, zero
    call cons                       ; (body)
    pop dstk, arg1                  ; params
    arg2, rv, zero
    call cons                       ; (params body)
    arg1, pbase, zero
    arg2, rv, zero
    call cons                       ; (env params body)
    arg1, sym_lambda, zero
    arg2, rv, zero
    call cons
    rets

; ev_make_body: elst = (e ...) -> rv = single expr or (begin e ...)
ev_make_body:
    enter
    arg1, elst, zero
    call car
    push dstk, rv
    arg1, elst, zero
    call cdr
    bz rv, emb_one
    pop dstk, arg1
    arg2, elst, zero
    arg1, sym_begin, zero
    call cons
    rets
emb_one:
    pop dstk, rv
    rets

; ev_lambda: (lambda params . body) in ex; captures cenv.
ev_lambda:
    apold, cenv, zero
    arg1, ex, zero
    call cadr
    pks, rv, zero
    arg1, ex, zero
    call cddr
    elst, rv, zero
    call ev_make_body
    ex, rv, zero
    pbase, apold, zero
    call closure_build
    ev_rets

ev_define:
    arg1, rst, zero
    call car
    bcons rv, ev_def_fn
    ask, rv, zero
    beq cenv, genv, ev_def_top
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    arg1, ask, zero
    arg2, rv, zero
    call cons
    arg2, cenv, zero
    call cons
    cenv, rv, zero
    rv, ask, zero
    ev_rets
ev_def_top:
    call ev_def_prebind
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    push dstk, rv
    call set_binding
    rv, ask, zero
    ev_rets

; ev_def_prebind: ask = name; extend genv/cenv with (name . nil).
ev_def_prebind:
    enter
    arg1, ask, zero
    arg2, zero, zero
    call cons
    arg1, rv, zero
    beq cenv, genv, ev_dpb_g
    arg2, cenv, zero
    call cons
    cenv, rv, zero
    rets
ev_dpb_g:
    arg2, genv, zero
    call cons
    genv, rv, zero
    cenv, rv, zero
    rets

ev_def_fn:
    arg1, rst, zero
    call car
    push dstk, rv
    arg1, rv, zero
    call car
    ask, rv, zero
    call ev_def_prebind
    pop dstk, arg1
    call cdr
    pks, rv, zero
    arg1, rst, zero
    call cdr
    elst, rv, zero
    call ev_make_body
    ex, rv, zero
    pbase, cenv, zero
    call closure_build
    push dstk, rv                   ; spill the closure across set_binding's GC
    call set_binding                ; consumes the spilled value (pops dstk -> arg2)
    rv, ask, zero
    ev_rets
