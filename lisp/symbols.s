; lisp/symbols.s -- symbol interning. Part of lisp.s.
; ===========================================================================
; Symbol interning
; ===========================================================================

; intern_sym cell, strlbl -- intern the null-terminated string at label strlbl
; and store the resulting symbol into `cell`. Collapses the three-line
; "load name / intern / stash" idiom used all through init_syms.
%macro intern_sym cell, strlbl
    set nameptr, [strlbl]
    call intern
    cell, rv, zero
%endm

; init_syms: intern the special-form / operator symbols and seed the global
; env with (t . t) so that `t` self-evaluates. The order here also fixes the
; addresses used by eval's usr_sym_min fast path: all of these land below the
; freeze point set at the end, so they read as special forms, not user names.
init_syms:
    enter
    intern_sym sym_quote,  s_quote
    intern_sym sym_atom,   s_atom
    intern_sym sym_eq,     s_eq
    intern_sym sym_car,    s_car
    intern_sym sym_cdr,    s_cdr
    intern_sym sym_cons,   s_cons
    intern_sym sym_cond,   s_cond
    intern_sym sym_lambda, s_lambda
    intern_sym sym_define, s_define
    intern_sym sym_t,      s_t
    intern_sym sym_nil,    s_nil
    intern_sym sym_add,    s_add
    intern_sym sym_sub,    s_sub
    intern_sym sym_mul,    s_mul
    intern_sym sym_div,    s_div
    intern_sym sym_mod,    s_mod
    intern_sym sym_numeq,  s_numeq
    intern_sym sym_lt,     s_lt
    intern_sym sym_putc,   s_putc
    intern_sym sym_getc,   s_getc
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
