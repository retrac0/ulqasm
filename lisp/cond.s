; lisp/cond.s -- cond and case (evcond + case_mode).

; evcond: eval first matching clause in ccls.
;   case_mode = 0 -> cond (test truthy); case_mode = 1 -> case (eq? datum).
evcond:
    enter
ec_loop:
    found, zero, zero
    bz ccls, ec_nil
    arg1, ccls, zero
    call car
    push dstk, rv
    arg1, rv, zero
    call car
    beq rv, sym_else, ec_else
    bnz case_mode, ec_case_test
    ex, rv, zero
    push dstk, ccls
    call eval
    pop dstk, ccls
    bnz rv, ec_eval_result
    drop dstk
    arg1, ccls, zero
    call cdr
    ccls, rv, zero
    jmp ec_loop
ec_case_test:
    elst, rv, zero
    call eca_datums
    bnz found, ec_eval_result
    drop dstk
    arg1, ccls, zero
    call cdr
    ccls, rv, zero
    jmp ec_loop
ec_else:
    pop dstk, cclz
    jmp ec_eval_clause
ec_eval_result:
    cond_tv, rv, zero
    pop dstk, cclz
ec_eval_clause:
    arg1, cclz, zero
    call cdr               ; body list (forms after the test)
    bz rv, ec_bodyless
    push dstk, rv          ; save body list
    arg1, rv, zero
    call car               ; first body form (to check for =>)
    beq rv, sym_arrow, ec_arrow
    pop dstk, arg1         ; body list -> arg1
    call car               ; first (and typically only) body form
    ex, rv, zero
    call eval
    rets
ec_bodyless:
    rv, cond_tv, zero
    rets
ec_arrow:
    pop dstk, arg1
    call cadr
    ex, rv, zero
    call eval
    fn, rv, zero
    arg1, cond_tv, zero
    arg2, zero, zero
    call cons
    argl, rv, zero
    call apply
    rets
ec_nil:
    rv, zero, zero
    rets

ev_condf:
    ccls, rst, zero
    case_mode, zero, zero          ; cond: match on a truthy test
ev_cc_run:
    call evcond
    ev_rets

ev_casef:
    push dstk, rst
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    case_key, rv, zero
    pop dstk, rst
    arg1, rst, zero
    call cdr
    ccls, rv, zero
    case_mode, one, zero           ; case: match key against each clause's datums
    jmp ev_cc_run

eca_datums:
    enter
    found, zero, zero
ecd_loop:
    bz elst, ecd_done
    arg1, elst, zero
    call car
    arg1, case_key, zero
    arg2, rv, zero
    call do_eq
    bnz rv, ecd_hit
    arg1, elst, zero
    call cdr
    elst, rv, zero
    jmp ecd_loop
ecd_hit:
    found, one, zero
ecd_done:
    rets
