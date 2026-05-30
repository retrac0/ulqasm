; lisp/engine.s -- eval entry, combination dispatch, evlis, ev_apply.

; eval: evaluate expression `ex` in environment `cenv`; result in `rv`.
eval:
    enter
    bge estk_sp, [ESTK_MAX], ev_no_estk
    add nptr, estk_base, estk_sp
    st nptr, ex
    inc estk_sp
ev_no_estk:
%ifeq LISP_DEBUG 1
    call debug_trace_eval
%endif
    bz ex, ev_nil
    bcons ex, ev_cons
    bfixc ex, ev_self
    ask, ex, zero
    asl, cenv, zero
    call assoc
    bnz found, ev_done
    set pptr, [str_err_unbound]
    jmp raise
ev_done:
    ev_rets
ev_self:
    rv, ex, zero
    ev_rets
ev_nil:
    rv, zero, zero
    ev_rets

ev_cons:
    arg1, ex, zero
    call car
    opp, rv, zero
    arg1, ex, zero
    call cdr
    rst, rv, zero
%include "dispatch.s"

ev_apply:
    push dstk, rst
    ex, opp, zero
    call eval
    pop dstk, rst
    push dstk, rv
    elst, rst, zero
    call evlis
    argl, rv, zero
    pop dstk, fn
    call apply
    ev_rets

ev_applyprim:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    push dstk, rv
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    pop dstk, fn
    argl, rv, zero
    call apply
    ev_rets

; evlis: evaluate each expression in elst; rv = list of values.
evlis:
    enter
    bz elst, el_nil
    arg1, elst, zero
    call cdr
    push dstk, rv
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, elst
    push dstk, rv
    call evlis
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets
el_nil:
    rv, zero, zero
    rets
