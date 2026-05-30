; lisp/eval.s -- the metacircular evaluator, special forms, fixnum arithmetic,
; and the environment helpers. Part of lisp.s.
; ===========================================================================
; The evaluator
; ===========================================================================

%macro ev_rets
    %gensym done
    bz estk_sp, done
    dec estk_sp
done:
    rets
%endm

; eval: evaluate expression `ex` in environment `cenv`; result in `rv`.
eval:
    enter
    bge estk_sp, [ESTK_MAX], ev_no_estk
    add nptr, estk_base, estk_sp
    st nptr, ex
    inc estk_sp
ev_no_estk:
%ifeq LISP_DEBUG 1
    call debug_trace_eval
%endif
    bz ex, ev_nil
    bcons ex, ev_cons
    bfixc ex, ev_self              ; fixnum: self-evaluating
    ask, ex, zero
    asl, cenv, zero
    call assoc
    bnz found, ev_done
    set pptr, [str_err_unbound]
    jmp raise
ev_done:
    ev_rets
ev_self:
    rv, ex, zero
    ev_rets
ev_nil:
    rv, zero, zero
    ev_rets

ev_cons:
    arg1, ex, zero
    call car
    opp, rv, zero
    arg1, ex, zero
    call cdr
    rst, rv, zero
    bge opp, usr_sym_min, ev_apply
    beq opp, sym_add,    ev_add
    beq opp, sym_sub,    ev_sub
    beq opp, sym_mul,    ev_mul
    beq opp, sym_div,    ev_div
    beq opp, sym_lt,     ev_lt
    beq opp, sym_gt,     ev_gt
    beq opp, sym_lte,    ev_lte
    beq opp, sym_gte,    ev_gte
    beq opp, sym_numeq,  ev_numeq
    beq opp, sym_cond,   ev_condf
    beq opp, sym_if,     ev_if
    beq opp, sym_begin,  ev_beginf
    beq opp, sym_let,    ev_letf
    beq opp, sym_letstar,ev_letstarf
    beq opp, sym_letrec, ev_letrecf
    beq opp, sym_setbang, ev_setbangf
    beq opp, sym_car,    ev_car
    beq opp, sym_cdr,    ev_cdr
    beq opp, sym_cons,   ev_consf
    beq opp, sym_quote,  ev_quote
    beq opp, sym_atom,   ev_atom
    beq opp, sym_pairq,  ev_pairq
    beq opp, sym_nullq,  ev_nullq
    beq opp, sym_not,    ev_not
    beq opp, sym_eq,     ev_eq
    beq opp, sym_eqvq,   ev_eq
    beq opp, sym_mod,    ev_mod
    beq opp, sym_remainder, ev_remainder
    beq opp, sym_define, ev_define
    beq opp, sym_lambda, ev_lambda
    beq opp, sym_putc,   ev_putc
    beq opp, sym_getc,   ev_getc
    beq opp, sym_apply,  ev_applyprim
    beq opp, sym_write,  ev_write
    beq opp, sym_display,ev_display
    beq opp, sym_eval,   ev_evalprim
    beq opp, sym_import, ev_import
    beq opp, sym_guard,  ev_guardf
    jmp ev_apply

ev_quote:
    arg1, rst, zero
    call car
    ev_rets

; ev_lambda: build (lambda env params body) closure capturing cenv.
ev_lambda:
    apold, cenv, zero              ; save env (GC root)
    arg1, ex, zero
    call cadr
    push dstk, rv                   ; params
    arg1, ex, zero
    call cddr
    elst, rv, zero
    call ev_make_body
    arg2, zero, zero
    arg1, rv, zero
    call cons                       ; (body . nil)
    pop dstk, arg1                  ; params
    arg2, rv, zero
    call cons                       ; (params body ...)
    arg1, apold, zero
    arg2, rv, zero
    call cons                       ; (env params body)
    arg1, sym_lambda, zero
    arg2, rv, zero
    call cons
    ev_rets

; ev_make_body: elst = (e ...) -> rv = single expr or (begin e ...)
ev_make_body:
    enter
    arg1, elst, zero
    call car
    push dstk, rv
    arg1, elst, zero
    call cdr
    bz rv, emb_one
    pop dstk, arg1
    arg2, elst, zero
    arg1, sym_begin, zero
    call cons
    rets
emb_one:
    pop dstk, rv
    rets

ev_atom:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call do_atom
    ev_rets

ev_pairq:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call do_pair
    ev_rets

ev_nullq:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call do_null
    ev_rets

ev_not:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call do_not
    ev_rets

ev_car:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call car
    ev_rets

ev_cdr:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call cdr
    ev_rets

ev_eq:
    call eval2
    call do_eq
    ev_rets

ev_consf:
    call eval2
    call cons
    ev_rets

ev_condf:
    ccls, rst, zero
    call evcond
    ev_rets

ev_if:
    push dstk, rst
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, rst
    bz rv, ev_if_alt
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    ev_rets
ev_if_alt:
    arg1, rst, zero
    call caddr
    ex, rv, zero
    call eval
    ev_rets

ev_beginf:
    arg1, ex, zero
    call cdr
    elst, rv, zero
    call evbegin
    ev_rets

; evbegin: evaluate each form in elst; rv = last value.
evbegin:
    enter
eb_loop:
    bz elst, eb_nil
    push dstk, elst                  ; save cursor across eval
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    set evbeg_rv, rv                 ; last result (cdr clobbers rv)
    pop dstk, elst
    arg1, elst, zero
    call cdr
    elst, rv, zero
    jmp eb_loop
eb_nil:
    set rv, evbeg_rv
    rets

ev_letf:
    push dstk, cenv
    arg1, rst, zero
    call cdr                        ; body forms
    push dstk, rv
    arg1, rst, zero
    call car                        ; bindings
    elst, rv, zero
    call ev_bind_inits
    push dstk, rv                   ; new environment
    pop dstk, cenv
    pop dstk, elst                  ; body forms
    call evbegin
    pop dstk, cenv
    ev_rets

ev_letstarf:
    push dstk, cenv
    arg1, rst, zero
    call cdr
    push dstk, rv                   ; body forms
    arg1, rst, zero
    call car
    elst, rv, zero                  ; bindings
    call ev_letstar_bind
    pop dstk, elst                  ; body forms
    call evbegin
    pop dstk, cenv
    ev_rets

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
    call eval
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

ev_letrecf:
    push dstk, cenv
    arg1, rst, zero
    call cdr
    push dstk, rv                   ; body forms
    arg1, rst, zero
    call car
    elst, rv, zero                  ; bindings
    call ev_letrec_setup
    arg1, rst, zero
    call car
    elst, rv, zero                  ; bindings again for inits
    call ev_letrec_inits
    pop dstk, elst                  ; body forms
    call evbegin
    pop dstk, cenv
    ev_rets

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

; ev_letrec_inits: eval each init and set! the name.
ev_letrec_inits:
    enter
    bz elst, elri_done
    arg1, elst, zero
    call car
    push dstk, rv
    arg1, elst, zero
    call cdr
    elst, rv, zero
    pop dstk, arg1
    call car
    push dstk, rv
    call cadr
    ex, rv, zero
    call eval
    pop dstk, ask
    push dstk, rv
    call set_binding
    call ev_letrec_inits
elri_done:
    rets

ev_setbangf:
    arg1, rst, zero
    call car
    push dstk, rv                   ; name (GC root)
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    push dstk, rv                   ; value
    pop dstk, arg2                  ; value
    pop dstk, ask                   ; name
    push dstk, arg2                 ; value for set_binding
    call set_binding
    rv, arg2, zero
    ev_rets

; set_binding: ask = name, value on stack top; mutates binding in cenv.
set_binding:
    enter
    pop dstk, arg2                  ; value
    asl, cenv, zero
    call setb_loop
    bnz found, sb_ok
    asl, genv, zero
    call setb_loop
    bnz found, sb_ok
    found, zero, zero
    rets
sb_ok:
    rv, arg2, zero
    rets

setb_loop:
    enter
sbl_loop:
    bz asl, sb_nf
    arg1, asl, zero
    call car
    aspair, rv, zero
    arg1, aspair, zero
    call car
    beq rv, ask, sb_hit
    arg1, asl, zero
    call cdr
    asl, rv, zero
    jmp sbl_loop
sb_nf:
    found, zero, zero
    rets
sb_hit:
    arg1, aspair, zero
    arg2, arg2, zero
    call set_cdr
    found, one, zero
    rets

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
    push dstk, rv
    call cadr
    ex, rv, zero
    call eval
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

ev_define:
    arg1, rst, zero
    call car
    bcons rv, ev_def_fn
    ; (define name expr)
    ask, rv, zero                  ; save name (GC root)
    beq cenv, genv, ev_def_top
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    arg1, ask, zero
    arg2, rv, zero
    call cons
    arg2, cenv, zero
    call cons
    cenv, rv, zero
    rv, ask, zero
    ev_rets
ev_def_top:
    call ev_def_prebind
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    push dstk, rv
    call set_binding
    rv, ask, zero
    ev_rets

; ev_def_prebind: ask = name; extend genv/cenv with (name . nil).
ev_def_prebind:
    enter
    arg1, ask, zero
    arg2, zero, zero
    call cons
    arg1, rv, zero
    beq cenv, genv, ev_dpb_g
    arg2, cenv, zero
    call cons
    cenv, rv, zero
    rets
ev_dpb_g:
    arg2, genv, zero
    call cons
    genv, rv, zero
    cenv, rv, zero
    rets

ev_def_fn:
    arg1, rst, zero
    call car                     ; (name . params)
    push dstk, rv
    arg1, rv, zero
    call car
    ask, rv, zero                ; name
    call ev_def_prebind
    pop dstk, arg1
    call cdr                     ; params
    push dstk, rv
    arg1, rst, zero
    call cdr                     ; body forms
    elst, rv, zero
    call ev_make_body
    arg2, zero, zero
    arg1, rv, zero
    call cons                       ; (body . nil)
    pop dstk, arg1                  ; params
    arg2, rv, zero
    call cons                       ; (params body ...)
    arg1, cenv, zero
    arg2, rv, zero
    call cons                    ; (env params body)
    arg1, sym_lambda, zero
    arg2, rv, zero
    call cons                    ; closure
    push dstk, rv
    call set_binding
    pop dstk, rv
    rv, ask, zero
    ev_rets

; --- fixnum arithmetic / comparison ----------------------------------------

ev_add:
    call eval2
    call untag2
    bz numok, ev_numerr
    add nr, na, nb
    tag_fixnum rv, nr
    ev_rets
ev_sub:
    call eval2
    call untag2
    bz numok, ev_numerr
    sub nr, na, nb
    tag_fixnum rv, nr
    ev_rets
ev_mul:
    call eval2
    call untag2
    bz numok, ev_numerr
    msa, zero, zero
    blt na, sign_bias, ev_mul_b
    msa, one, zero
ev_mul_b:
    msb, zero, zero
    blt nb, sign_bias, ev_mul_mag
    msb, one, zero
ev_mul_mag:
    abs na, na
    abs nb, nb
    ble nb, na, ev_mul_go
    mov nr, na
    mov na, nb
    mov nb, nr
ev_mul_go:
    mul nr, na, nb
    beq msa, msb, ev_mul_store
    neg nr, nr
ev_mul_store:
    tag_fixnum rv, nr
    ev_rets
ev_div:
    call eval2
    call untag2
    bz numok, ev_numerr
    bz nb, ev_numerr
    idiv nr, na, nb
    tag_fixnum rv, nr
    ev_rets
ev_mod:
    call eval2
    call untag2
    bz numok, ev_numerr
    bz nb, ev_numerr
    imod nr, na, nb
    tag_fixnum rv, nr
    ev_rets
ev_remainder:
    call eval2
    call untag2
    bz numok, ev_numerr
    bz nb, ev_numerr
    imod nr, na, nb
    bz nr, ev_rem_store
    blt nb, zero, ev_rem_neg
    bge nr, zero, ev_rem_store
    add nr, nr, nb
    bge nr, zero, ev_rem_store
    add nr, nr, nb
    jmp ev_rem_store
ev_rem_neg:
    blt nr, zero, ev_rem_store
    add nr, nr, nb
ev_rem_store:
    tag_fixnum rv, nr
    ev_rets
ev_numeq:
    call eval2
    call untag2
    bz numok, ev_numerr
    beq na, nb, ev_num_t
    rv, zero, zero
    ev_rets
ev_lt:
    call eval2
    call untag2
    bz numok, ev_numerr
    blts na, nb, ev_num_t
    rv, zero, zero
    ev_rets
ev_gt:
    call eval2
    call untag2
    bz numok, ev_numerr
    blts nb, na, ev_num_t
    rv, zero, zero
    ev_rets
ev_lte:
    call eval2
    call untag2
    bz numok, ev_numerr
    blts na, nb, ev_num_t
    beq na, nb, ev_num_t
    rv, zero, zero
    ev_rets
ev_gte:
    call eval2
    call untag2
    bz numok, ev_numerr
    blts nb, na, ev_num_t
    beq na, nb, ev_num_t
    rv, zero, zero
    ev_rets
ev_num_t:
    rv, sym_tf, zero
    ev_rets
ev_num_f:
    rv, zero, zero
    ev_rets
ev_numerr:
    set pptr, [str_err_num]
    jmp raise

ev_putc:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    sub pchr, rv, fixtag
    call putc
    rv, zero, zero
    ev_rets

ev_getc:
    call getc
    tag_fixnum rv, pchr
    ev_rets

ev_write:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    pox, rv, zero
    call print_obj
    rv, zero, zero
    ev_rets

ev_display:
    jmp ev_write

ev_evalprim:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    push dstk, rv
    arg1, rst, zero
    call cdr
    bz rv, ev_eval_genv
    arg1, rv, zero
    call car
    ex, rv, zero
    call eval
    push dstk, cenv
    cenv, rv, zero
    jmp ev_eval_go
ev_eval_genv:
    push dstk, cenv
    cenv, genv, zero
ev_eval_go:
    pop dstk, ex
    call eval
    pop dstk, cenv
    ev_rets

ev_import:
    rv, zero, zero
    ev_rets

ev_guardf:
    arg1, rst, zero
    call cddr
    elst, rv, zero
    call evbegin
    ev_rets

ev_applyprim:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    push dstk, rv
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    pop dstk, fn
    argl, rv, zero
    call apply
    ev_rets

ev_apply:
    push dstk, rst
    ex, opp, zero
    call eval
    pop dstk, rst
    push dstk, rv
    elst, rst, zero
    call evlis
    argl, rv, zero
    pop dstk, fn
    call apply
    ev_rets

eval2:
    enter
    push dstk, rst
    arg1, rst, zero
    call cadr
    push dstk, rv
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, ex
    push dstk, rv
    call eval
    pop dstk, arg1
    arg2, rv, zero
    pop dstk, rst
    rets

untag2:
    numok, zero, zero
    bnfix arg1, u2_no
    bnfix arg2, u2_no
    sub na, arg1, fixtag
    blt na, fsign, u2_a_done
    sub na, na, fixtag
u2_a_done:
    sub nb, arg2, fixtag
    blt nb, fsign, u2_b_done
    sub nb, nb, fixtag
u2_b_done:
    numok, one, zero
    retl
u2_no:
    retl

evlis:
    enter
    bz elst, el_nil
    arg1, elst, zero
    call cdr
    push dstk, rv
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, elst
    push dstk, rv
    call evlis
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets
el_nil:
    rv, zero, zero
    rets

evcond:
    enter
ec_loop:
    bz ccls, ec_nil
    arg1, ccls, zero
    call car
    push dstk, rv
    arg1, rv, zero
    call car
    beq rv, sym_else, ec_else
    ex, rv, zero
    push dstk, ccls
    call eval
    pop dstk, ccls
    bnz rv, ec_hit
    drop dstk
    arg1, ccls, zero
    call cdr
    ccls, rv, zero
    jmp ec_loop
ec_else:
    pop dstk, cclz
    arg1, cclz, zero
    call cadr
    ex, rv, zero
    call eval
    rets
ec_hit:
    pop dstk, cclz
    arg1, cclz, zero
    call cadr
    ex, rv, zero
    call eval
    rets
ec_nil:
    rv, zero, zero
    rets

; apply: (lambda env params body) with captured lexical env.
apply:
    enter
    bcons fn, ap_fn
    jmp ap_err
ap_fn:
    arg1, fn, zero
    call car
    bne rv, sym_lambda, ap_err
    arg1, fn, zero
    call cadddr
    bz rv, ap_err
    ex, rv, zero                   ; body (GC root)
    arg1, fn, zero
    call caddr
    pks, rv, zero                  ; params
    arg1, fn, zero
    call cadr
    pbase, rv, zero                ; captured env
    pvs, argl, zero
    call pairlis
    bnz pks, ap_arity
    bnz pvs, ap_arity
    push dstk, cenv
    cenv, rv, zero
    call eval
    pop dstk, cenv
    rets
ap_arity:
    set pptr, [str_err_arity]
    jmp raise
ap_err:
    set pptr, [str_err_fn]
    jmp raise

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

assoc:
    enter
as_loop:
    bz asl, as_nf
    arg1, asl, zero
    call car
    aspair, rv, zero
    arg1, aspair, zero
    call car
    beq rv, ask, as_hit
    arg1, asl, zero
    call cdr
    asl, rv, zero
    jmp as_loop
as_hit:
    arg1, aspair, zero
    call cdr
    found, one, zero
    rets
as_nf:
    found, zero, zero
    rv, zero, zero
    rets
