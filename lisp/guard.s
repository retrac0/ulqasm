; lisp/guard.s -- guard and signal.
; Frame: (var . (clauses . snap)), snap = (estk . (dlim . (denv . cenv)))

; Mark active handler (gask/gcls); full frame stack deferred.
guard_push:
    gstk, one, zero
    retl

guard_pop:
    gstk, zero, zero
    retl

ev_guardf:
    arg1, rst, zero
    call car
    push dstk, rv
    arg1, rv, zero
    call car
    ask, rv, zero
    pop dstk, arg1
    call cdr
    gcls, rv, zero
    arg1, rst, zero
    call cdr
    gbod, rv, zero
    gask, ask, zero
    call guard_push
    arg1, gbod, zero
    bcons arg1, eg_list
    ex, arg1, zero
    jmp eg_eval
eg_list:
    call car
    ex, rv, zero
eg_eval:
    call eval
    call guard_pop
    ev_rets

dispatch_signal:
    bz gstk, ds_uncaught
    ask, gask, zero
    arg1, ask, zero
    arg2, exn, zero
    call cons
    arg1, rv, zero
    arg2, cenv, zero
    call cons
    cenv, rv, zero
    arg1, gcls, zero
    call car
    arg1, rv, zero
    call cadr
    ex, rv, zero
    call eval
    call guard_pop
    rets
ds_uncaught:
    set pptr, [str_err_guard]
    call puts
    call print_expr_stack
    estk_sp, zero, zero
    mov dstk, dstk_top
    mov rstk, rstk_top
    jmp repl_loop

ev_signalf:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    exn, rv, zero
    call dispatch_signal
    ev_rets
