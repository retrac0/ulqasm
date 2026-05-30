; lisp/seq.s -- quote, if, begin.

ev_quote:
    arg1, rst, zero
    call car
    ev_rets

ev_if:
    push dstk, rst
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, rst
    bz rv, ev_if_alt
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    ev_rets
ev_if_alt:
    arg1, rst, zero
    call caddr
    ex, rv, zero
    call eval
    ev_rets

ev_beginf:
    arg1, ex, zero
    call cdr
    elst, rv, zero
    call evbegin
    ev_rets

; evbegin: evaluate each form in elst; rv = last value.
evbegin:
    enter
eb_loop:
    bz elst, eb_nil
    push dstk, elst
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    set evbeg_rv, rv
    pop dstk, elst
    arg1, elst, zero
    call cdr
    elst, rv, zero
    jmp eb_loop
eb_nil:
    set rv, evbeg_rv
    rets
