; lisp/symbols.s -- symbol interning. Part of lisp.s.
; ===========================================================================
; Symbol interning
; ===========================================================================

; init_syms: intern the special-form / operator symbols and seed the global
; env with (t . t) so that `t` self-evaluates.
init_syms:
    enter
    set nameptr, [s_quote]
    call intern
    sym_quote, rv, zero
    set nameptr, [s_atom]
    call intern
    sym_atom, rv, zero
    set nameptr, [s_eq]
    call intern
    sym_eq, rv, zero
    set nameptr, [s_car]
    call intern
    sym_car, rv, zero
    set nameptr, [s_cdr]
    call intern
    sym_cdr, rv, zero
    set nameptr, [s_cons]
    call intern
    sym_cons, rv, zero
    set nameptr, [s_cond]
    call intern
    sym_cond, rv, zero
    set nameptr, [s_lambda]
    call intern
    sym_lambda, rv, zero
    set nameptr, [s_define]
    call intern
    sym_define, rv, zero
    set nameptr, [s_t]
    call intern
    sym_t, rv, zero
    set nameptr, [s_nil]
    call intern
    sym_nil, rv, zero
    set nameptr, [s_add]
    call intern
    sym_add, rv, zero
    set nameptr, [s_sub]
    call intern
    sym_sub, rv, zero
    set nameptr, [s_mul]
    call intern
    sym_mul, rv, zero
    set nameptr, [s_div]
    call intern
    sym_div, rv, zero
    set nameptr, [s_mod]
    call intern
    sym_mod, rv, zero
    set nameptr, [s_numeq]
    call intern
    sym_numeq, rv, zero
    set nameptr, [s_lt]
    call intern
    sym_lt, rv, zero
    set nameptr, [s_putc]
    call intern
    sym_putc, rv, zero
    ; Freeze the special-form / user-symbol boundary: every name interned from
    ; here on (i.e. from user input) lands at usr_sym_min or above, which lets
    ; eval route function applications without scanning the special-form table.
    usr_sym_min, sym_free, zero
    ; genv = ( (t . t) )
    arg1, sym_t, zero
    arg2, sym_t, zero
    call cons                      ; rv = (t . t)
    arg1, rv, zero
    arg2, zero, zero
    call cons                      ; rv = ((t . t))
    genv, rv, zero
    rets

; intern: look up the null-terminated string at mem[nameptr]; return its
; address in `rv`, creating a new symbol if needed.
intern:
    enter
    iidx, zero, zero
in_loop:
    bge iidx, sym_count, in_new
    add slptr, symlist_base, iidx
    ld iref, slptr
    sea, iref, zero
    seb, nameptr, zero
    call streq
    bnz rv, in_found
    inc iidx
    jmp in_loop
in_found:
    rv, iref, zero
    rets
in_new:
    iref, sym_free, zero
    srcp, nameptr, zero
in_copy:
    ld ich, srcp
    dstp, sym_free, zero
    st dstp, ich
    inc sym_free
    inc srcp
    bnz ich, in_copy
    add slptr, symlist_base, sym_count
    st slptr, iref
    inc sym_count
    rv, iref, zero
    rets

; streq: rv = 1 if the null-terminated strings at mem[sea] and mem[seb] are
; equal, else 0. Leaf.
streq:
    pa, sea, zero
    pb, seb, zero
se_loop:
    ld ca, pa
    ld cb, pb
    bne ca, cb, se_ne
    bz ca, se_eq
    inc pa
    inc pb
    jmp se_loop
se_ne:
    rv, zero, zero
    retl
se_eq:
    rv, one, zero
    retl
