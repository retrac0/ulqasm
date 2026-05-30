; lisp/logic.s -- short-circuit and/or.

EV_CDR_FORMS ev_andf, ev_and, ev_and_empty
EV_CDR_FORMS ev_orf,  ev_or,  ev_or_empty

ev_and:
    enter
    bz elst, ev_and_empty
ev_and_loop:
    bz elst, ev_and_done
    push dstk, elst
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, elst
    bz rv, ev_and_fail
    set evbeg_rv, rv
    arg1, elst, zero
    call cdr
    elst, rv, zero
    jmp ev_and_loop
ev_and_done:
    set rv, evbeg_rv
    rets
ev_and_empty:
    rv, sym_tf, zero
    rets
ev_and_fail:
    rv, zero, zero
    rets

ev_or:
    enter
    bz elst, ev_or_empty
ev_or_loop:
    bz elst, ev_or_fail
    push dstk, elst
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, elst
    bnz rv, ev_or_hit
    arg1, elst, zero
    call cdr
    elst, rv, zero
    jmp ev_or_loop
ev_or_hit:
    set evbeg_rv, rv
ev_or_done:
    set rv, evbeg_rv
    rets
ev_or_empty:
    rv, zero, zero
    rets
ev_or_fail:
    rv, zero, zero
    rets
