; lisp/dynamic.s -- dynamic environment (fluid-let) and lookup.

lookup:
    enter
    dfl, denv, zero
lk_dyn:
    bz dfl, lk_lex
    arg1, dfl, zero
    call car
    asl, rv, zero
    call alist_find
    bnz found, lk_hit
    arg1, dfl, zero
    call cdr
    dfl, rv, zero
    jmp lk_dyn
lk_lex:
    asl, cenv, zero
    call alist_find
    bnz found, lk_hit
    asl, genv, zero                ; free variable: fall through to the globals,
    call alist_find                ; so forward / mutually-recursive top-level
    bnz found, lk_hit              ; defines resolve (a closure captures a genv
    found, zero, zero              ; snapshot, which may predate the callee)
    rv, zero, zero
    rets
lk_hit:
    arg1, aspair, zero
    call cdr
    rets

set_binding_lookup:
    enter
    pop dstk, arg2
    call lookup
    bnz found, sbl_dyn
    asl, genv, zero
    call alist_set
    bnz found, sbl_ok
    found, zero, zero
    rets
sbl_dyn:
    call alist_set
    bnz found, sbl_ok
    asl, genv, zero
    call alist_set
sbl_ok:
    rv, arg2, zero
    rets

dyn_push_frame:
    enter
    push dstk, denv
    pks, zero, zero
    pvs, zero, zero
    call dpf_loop
    pbase, zero, zero
    call pairlis
    arg1, rv, zero
    arg2, denv, zero
    call cons
    denv, rv, zero
    rets
dpf_loop:
    enter
    bz elst, dpf_done
    arg1, elst, zero
    call car
    push dstk, rv
    arg1, elst, zero
    call cdr
    elst, rv, zero
    pop dstk, arg1
    call car
    push dstk, rv                   ; name
    call cadr
    ex, rv, zero
    push dstk, elst                 ; spill loop-carried roots across eval: a
    push dstk, pks                  ; user-call init runs the evaluator, which
    push dstk, pvs                  ; reuses elst/pks/pvs as its own scratch
    call eval
    pop dstk, pvs
    pop dstk, pks
    pop dstk, elst
    pop dstk, arg1                  ; name
    push dstk, rv                   ; value
    arg2, pks, zero
    call cons
    pks, rv, zero
    pop dstk, arg1                  ; value
    arg2, pvs, zero
    call cons
    pvs, rv, zero
    call dpf_loop
dpf_done:
    rets

dyn_pop_frame:
    pop dstk, denv
    retl

; (fluid-let ((var init) ...) body ...)
; Dynamic-extent form: the body is evaluated non-tail (via evbegin) so denv can
; be restored afterward. A tail call through the body costs this one frame.
ev_fluidf:
    push dstk, cenv
    arg1, rst, zero
    call cdr
    push dstk, rv
    arg1, rst, zero
    call car
    elst, rv, zero
    call dyn_push_frame
    pop dstk, dfl
    pop dstk, elst
    push dstk, dfl
    call evbegin
    call dyn_pop_frame
    pop dstk, cenv
    ev_rets
