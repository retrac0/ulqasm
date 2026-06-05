; lisp/dispatch.s -- operator dispatch (included inside ev_cons).
; New builtins: strings.s, data.s, symbols.s (before usr_sym_min), then here.

    bge opp, usr_sym_min, ev_apply
    ; --- special forms ---
    DEF_OP sym_quote,  ev_quote
    DEF_OP sym_if,     ev_if
    DEF_OP sym_begin,  ev_beginf
    DEF_OP sym_cond,   ev_condf
    DEF_OP sym_when,   ev_whenf
    DEF_OP sym_unless, ev_unlessf
    DEF_OP sym_and,    ev_andf
    DEF_OP sym_or,     ev_orf
    DEF_OP sym_case,   ev_casef
    DEF_OP sym_let,    ev_letf
    DEF_OP sym_letstar,ev_letstarf
    DEF_OP sym_letrec, ev_letrecf
    DEF_OP sym_setbang, ev_setbangf
    DEF_OP sym_lambda, ev_lambda
    DEF_OP sym_define, ev_define
    DEF_OP sym_guard,  ev_guardf
    DEF_OP sym_fluid,  ev_fluidf
    DEF_OP sym_raise,  ev_raisef
    DEF_OP sym_reset,  ev_resetf
    DEF_OP sym_shift,  ev_shiftf
    ; --- list primitives ---
    DEF_OP sym_car,    ev_car
    DEF_OP sym_cdr,    ev_cdr
    DEF_OP sym_cadr,   ev_cadr
    DEF_OP sym_caddr,  ev_caddr
    DEF_OP sym_cadddr, ev_cadddr
    DEF_OP sym_cddr,   ev_cddr
    DEF_OP sym_caar,   ev_caar
    DEF_OP sym_cdar,   ev_cdar
    DEF_OP sym_cdddr,  ev_cdddr
    DEF_OP sym_cons,   ev_consf
    DEF_OP sym_list,   ev_listf
    DEF_OP sym_setcdrbang, ev_setcdrbangf
    DEF_OP sym_pairq,  ev_pair
    DEF_OP sym_nullq,  ev_null
    DEF_OP sym_listq,  ev_listq
    DEF_OP sym_not,    ev_not
    DEF_OP sym_eq,     ev_eq
    DEF_OP sym_eqvq,   ev_eq
    ; --- fixnums ---
    DEF_OP sym_add,    ev_add
    DEF_OP sym_sub,    ev_sub
    DEF_OP sym_mul,    ev_mul
    DEF_OP sym_div,    ev_div
    DEF_OP sym_quotient, ev_quotient
    DEF_OP sym_mod,    ev_mod
    DEF_OP sym_modulo, ev_modulo
    DEF_OP sym_remainder, ev_remainder
    DEF_OP sym_numeq,  ev_numeq
    DEF_OP sym_lt,     ev_lt
    DEF_OP sym_gt,     ev_gt
    DEF_OP sym_lte,    ev_lte
    DEF_OP sym_gte,    ev_gte
    DEF_OP sym_zeroq,  ev_zero
    DEF_OP sym_numberq, ev_fixnum
    ; integer? / exact-integer? are NOT dispatched here: they fall through to
    ; ev_apply and resolve to the type-generic versions in numerics.lisp (which
    ; recognise bignums too). The fixnum-only base predicate is `fixnum?`.
    ; --- I/O and apply ---
    DEF_OP sym_putc,   ev_putc
    DEF_OP sym_getc,   ev_getc
    DEF_OP sym_apply,  ev_applyprim
    DEF_OP sym_write,  ev_write
    DEF_OP sym_display,ev_write
    DEF_OP sym_eval,   ev_evalprim
    DEF_OP sym_chars_to_symbol, ev_chars_to_symbol
    DEF_OP sym_symbol_to_chars, ev_symbol_to_chars
    DEF_OP sym_peek_char, ev_peek_char
    DEF_OP sym_read_char, ev_read_char
    DEF_OP sym_read_line, ev_read_line
    DEF_OP sym_eof_objectq, ev_eof_objectq
    DEF_OP sym_use_lisp_reader, ev_use_lisp_reader
    jmp ev_apply
