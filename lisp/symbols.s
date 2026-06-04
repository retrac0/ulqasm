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

; bind_sym key, val -- genv = (cons (cons key val) genv)
%macro bind_sym key, val
    arg1, key, zero
    arg2, val, zero
    call cons
    push dstk, rv
    arg2, genv, zero
    pop dstk, arg1
    call cons
    genv, rv, zero
%endm

; init_syms: intern builtins and seed genv with the self-evaluating `true`.
init_syms:
    enter
    intern_sym sym_quote,  s_quote
    intern_sym sym_eq,     s_eq
    intern_sym sym_eqvq,   s_eqvq
    intern_sym sym_car,    s_car
    intern_sym sym_cdr,    s_cdr
    intern_sym sym_cons,   s_cons
    intern_sym sym_cond,   s_cond
    intern_sym sym_if,     s_if
    intern_sym sym_begin,  s_begin
    intern_sym sym_let,    s_let
    intern_sym sym_letstar,s_letstar
    intern_sym sym_letrec, s_letrec
    intern_sym sym_setbang,s_setbang
    intern_sym sym_lambda, s_lambda
    intern_sym sym_define, s_define
    intern_sym sym_else,   s_else
    intern_sym sym_true,   s_true
    intern_sym sym_nil,    s_nil
    intern_sym sym_add,    s_add
    intern_sym sym_sub,    s_sub
    intern_sym sym_mul,    s_mul
    intern_sym sym_div,    s_div
    intern_sym sym_mod,    s_mod
    intern_sym sym_remainder,s_remainder
    intern_sym sym_numeq,  s_numeq
    intern_sym sym_lt,     s_lt
    intern_sym sym_gt,     s_gt
    intern_sym sym_lte,    s_lte
    intern_sym sym_gte,    s_gte
    intern_sym sym_pairq,  s_pairq
    intern_sym sym_nullq,  s_nullq
    intern_sym sym_listq,  s_listq
    intern_sym sym_not,    s_not
    intern_sym sym_putc,   s_putc
    intern_sym sym_getc,   s_getc
    intern_sym sym_chars_to_symbol, s_chars_to_symbol
    intern_sym sym_symbol_to_chars, s_symbol_to_chars
    intern_sym sym_peek_char, s_peek_char
    intern_sym sym_read_char, s_read_char
    intern_sym sym_read_line, s_read_line
    intern_sym sym_eof_objectq, s_eof_objectq
    intern_sym sym_eof,    s_eof
    intern_sym sym_read,   s_read
    intern_sym sym_repl,   s_repl
    intern_sym sym_use_lisp_reader, s_use_lisp_reader
    intern_sym sym_apply,  s_apply
    intern_sym sym_write,  s_write
    intern_sym sym_display,s_display
    intern_sym sym_eval,   s_eval
    intern_sym sym_import, s_import
    intern_sym sym_guard,  s_guard
    intern_sym sym_fluid,  s_fluid
    intern_sym sym_raise,  s_raise
    intern_sym sym_reset,  s_reset
    intern_sym sym_shift,  s_shift
    intern_sym sym_cont,   s_cont
    intern_sym sym_and,    s_and
    intern_sym sym_or,     s_or
    intern_sym sym_case,   s_case
    intern_sym sym_list,   s_list
    intern_sym sym_setcdrbang,s_setcdrbang
    intern_sym sym_zeroq,  s_zeroq
    intern_sym sym_numberq,s_numberq
    intern_sym sym_integerq,s_integerq
    intern_sym sym_exactintegerq,s_exactintegerq
    intern_sym sym_quotient,s_quotient
    intern_sym sym_modulo, s_modulo
    intern_sym sym_when,   s_when
    intern_sym sym_unless, s_unless
    intern_sym sym_arrow,  s_arrow
    intern_sym sym_cadr,   s_cadr
    intern_sym sym_caddr,  s_caddr
    intern_sym sym_cadddr, s_cadddr
    intern_sym sym_cddr,   s_cddr
    intern_sym sym_caar,   s_caar
    intern_sym sym_cdar,   s_cdar
    intern_sym sym_cdddr,  s_cdddr
    sub usr_sym_min, sym_free, ram_base   ; offset form, to compare with symbol values
    bind_sym sym_true, sym_true
    rets

; intern: look up the null-terminated string at mem[nameptr]; return the
; interned symbol in `rv`, creating it if needed. The symbol's arena bookkeeping
; (sym_free, SYMLIST entries, iref) is in physical addresses, but the returned
; symbol VALUE is the arena offset (iref - RAM_BASE), keeping it below `fixtag`.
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
    sub rv, iref, ram_base
    rets
in_new:
    call check_sym_arena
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
    sub rv, iref, ram_base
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
