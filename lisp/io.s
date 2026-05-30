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

ev_evalprim:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    push dstk, rv
    arg1, rst, zero
    call cdr
    bz rv, ev_eval_genv
    arg1, rv, zero
    call car
    ex, rv, zero
    call eval
    push dstk, cenv
    cenv, rv, zero
    jmp ev_eval_go
ev_eval_genv:
    push dstk, cenv
    cenv, genv, zero
ev_eval_go:
    pop dstk, ex
    call eval
    pop dstk, cenv
    ev_rets
