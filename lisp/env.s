; lisp/env.s -- association lists, pairlis, and binding helpers.

; ===========================================================================
; Association lists
; ===========================================================================

; alist_find: search asl for pair whose car is ask; sets aspair and found.
alist_find:
    enter
    found, zero, zero
afl_loop:
    bz asl, afl_nf
    arg1, asl, zero
    call car
    aspair, rv, zero
    arg1, aspair, zero
    call car
    beq rv, ask, afl_hit
    arg1, asl, zero
    call cdr
    asl, rv, zero
    jmp afl_loop
afl_hit:
    found, one, zero
    rets
afl_nf:
    found, zero, zero
    rets

; assoc: rv = value for ask in asl, or nil; found = 1 on hit.
assoc:
    enter
    call alist_find
    bnz found, as_hit
    rv, zero, zero
    rets
as_hit:
    arg1, aspair, zero
    call cdr
    found, one, zero
    rets

; set_binding: ask = name, value on stack top; mutates binding in cenv or genv.
set_binding:
    enter
    pop dstk, arg2                  ; value
    asl, cenv, zero
    call alist_set
    bnz found, sb_ok
    asl, genv, zero
    call alist_set
    bnz found, sb_ok
    found, zero, zero
    rets
sb_ok:
    rv, arg2, zero
    rets

; alist_set: like alist_find but writes arg2 into the matched pair's cdr.
alist_set:
    enter
    call alist_find
    bnz found, als_hit
    found, zero, zero
    rets
als_hit:
    arg1, aspair, zero
    arg2, arg2, zero
    call set_cdr
    found, one, zero
    rets

; pairlis: extend pbase with parallel (pks . pvs); result in rv.
pairlis:
    enter
    bz pks, pl_base
    arg1, pks, zero
    call car
    push dstk, rv
    arg1, pvs, zero
    call car
    pv1, rv, zero
    pop dstk, arg1
    arg2, pv1, zero
    call cons
    push dstk, rv
    arg1, pks, zero
    call cdr
    pk2, rv, zero
    arg1, pvs, zero
    call cdr
    pv2, rv, zero
    pks, pk2, zero
    pvs, pv2, zero
    call pairlis
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets
pl_base:
    rv, pbase, zero
    rets

; ===========================================================================
; let / letrec binding helpers
; ===========================================================================

; ev_bind_inits: elst = ((x e) ...); rv = new env over cenv.
ev_bind_inits:
    enter
    push dstk, cenv
    pks, zero, zero
    pvs, zero, zero
    call ebi_loop
    pbase, cenv, zero
    call pairlis
    pop dstk, cenv
    rets

ebi_loop:
    enter
    bz elst, ebi_done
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
    call ebi_loop
ebi_done:
    rets

; ev_letstar_bind: walk bindings, extending cenv sequentially.
ev_letstar_bind:
    enter
    bz elst, elsb_done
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
    push dstk, elst                 ; preserve the remaining bindings: a user-call
    call eval                       ; init reuses elst as evaluator scratch
    pop dstk, elst
    pop dstk, arg1                  ; name
    arg2, rv, zero                  ; value
    call cons
    arg1, rv, zero
    arg2, cenv, zero
    call cons
    cenv, rv, zero
    call ev_letstar_bind
elsb_done:
    rets

; ev_letrec_setup: bind all names to nil in extended cenv.
ev_letrec_setup:
    enter
    bz elst, elrs_done
    arg1, elst, zero
    call car
    push dstk, rv
    arg1, elst, zero
    call cdr
    elst, rv, zero
    pop dstk, arg1
    call car
    push dstk, rv
    arg2, zero, zero
    pop dstk, arg1
    call cons
    arg1, rv, zero
    arg2, cenv, zero
    call cons
    cenv, rv, zero
    call ev_letrec_setup
elrs_done:
    rets

; elri_one: elst = ((var init)); eval init and set! var.
elri_one:
    enter
    arg1, elst, zero
    call car
    arg1, rv, zero
    call car
    ask, rv, zero
    call cadr
    ex, rv, zero
    push dstk, ask                  ; preserve the name across the init eval
    call eval                       ; (eval_loop overwrites `ask` on each lookup)
    pop dstk, ask
    push dstk, rv
    call set_binding
    rets

; elri_init_r: init bindings last-to-first so mutual lambdas see prior vars.
elri_init_r:
    enter
    bz elst, elri_init_done
    push dstk, elst
    arg1, elst, zero
    call cdr
    elst, rv, zero
    call elri_init_r
    pop dstk, elst
    call elri_one
elri_init_done:
    rets

; ev_letrec_inits: eval each init and set! (env already has nil placeholders).
ev_letrec_inits:
    enter
    call elri_init_r
    rets
