; lisp/contin.s -- delimited continuations (reset / shift).
;
; Minimal implementation: `reset` sets dlim to 1; `shift` passes a escape
; continuation k to (f k). Invoking (k v) supplies v as the value of the shift
; form. No full stack reification (no call/cc).

; Continuation value: (continuation) -- invoke sets shift_rv and k_invoked.

make_continuation:
    enter
    arg1, sym_cont, zero
    arg2, zero, zero
    call cons
    rets

; (reset expr)
ev_resetf:
    push dstk, dlim
    dlim, one, zero
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, dlim
    ev_rets

; (shift proc)
ev_shiftf:
    bz dlim, es_err
    call make_continuation
    shift_k, rv, zero
    k_invoked, zero, zero
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    fn, rv, zero
    arg1, shift_k, zero
    arg2, zero, zero
    call cons
    argl, rv, zero
    call apply
    bnz k_invoked, es_shifted
    ev_rets
es_shifted:
    rv, shift_rv, zero
    ev_rets
es_err:
    set pptr, [str_err_shift]
    jmp raise
