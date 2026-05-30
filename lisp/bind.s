; lisp/bind.s -- let / let* / letrec / set! / guard / list.

ev_letf:
    push dstk, cenv
    arg1, rst, zero
    call cdr
    push dstk, rv
    arg1, rst, zero
    call car
    elst, rv, zero
    call ev_bind_inits
    push dstk, rv
    pop dstk, cenv
    pop dstk, elst
    call evbegin
    pop dstk, cenv
    ev_rets

ev_letstarf:
    push dstk, cenv
    arg1, rst, zero
    call cdr
    push dstk, rv
    arg1, rst, zero
    call car
    elst, rv, zero
    call ev_letstar_bind
    pop dstk, elst
    call evbegin
    pop dstk, cenv
    ev_rets

ev_letrecf:
    push dstk, cenv
    arg1, rst, zero
    call cdr
    push dstk, rv
    arg1, rst, zero
    call car
    elst, rv, zero
    call ev_letrec_setup
    arg1, rst, zero
    call car
    elst, rv, zero
    call ev_letrec_inits
    pop dstk, elst
    call evbegin
    pop dstk, cenv
    ev_rets

ev_setbangf:
    arg1, rst, zero
    call car
    push dstk, rv
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    push dstk, rv
    pop dstk, arg2
    pop dstk, ask
    push dstk, arg2
    call set_binding
    rv, arg2, zero
    ev_rets

ev_listf:
    elst, rst, zero
    call evlis
    ev_rets

; (guard ...) -- body only until dynamic binding is implemented.
ev_guardf:
    arg1, rst, zero
    call cddr
    elst, rv, zero
    call evbegin
    ev_rets
