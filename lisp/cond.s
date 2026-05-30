; lisp/cond.s -- cond, case (via evcond + case_mode), and clause helpers.

; evcond: cond or case clauses in ccls; case_mode selects test style.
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
    pop dstk, cclz
ec_eval_clause:
    arg1, cclz, zero
    call cadr
    ex, rv, zero
    call eval
    rets
ec_nil:
    rv, zero, zero
    rets

ev_condf:
    ccls, rst, zero
ev_condf_tail:
    call evcond
    ex, rv, zero
    case_mode, zero, zero
    rv, ex, zero
    ev_rets

; (case key ((d ...) e) ... (else e))
ev_casef:
    arg1, rst, zero
    call car
    push dstk, rst
    ex, rv, zero
    rst, ex, zero
    call eval
    case_key, rv, zero
    pop dstk, rst
    arg1, rst, zero
    call cdr
    ccls, rv, zero
    case_mode, one, zero
    jmp ev_condf_tail

; eca_datums: elst = datum list; eq? each to case_key; sets found on match.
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
