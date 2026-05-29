; lisp/eval.s -- the metacircular evaluator, special forms, fixnum arithmetic,
; and the environment helpers. Part of lisp.s.
; ===========================================================================
; The evaluator
; ===========================================================================

; eval: evaluate expression `ex` in environment `cenv`; result in `rv`.
eval:
    enter
    bz ex, ev_nil
    bge ex, sign_bias, ev_cons
    bge ex, fixtag, ev_self        ; fixnum: self-evaluating
    ; symbol: assoc(ex, cenv); self-evaluate if unbound
    ask, ex, zero
    asl, cenv, zero
    call assoc
    bnz found, ev_done
    rv, ex, zero
ev_done:
    rets
ev_self:
    rv, ex, zero
    rets
ev_nil:
    rv, zero, zero
    rets

ev_cons:
    arg1, ex, zero
    call car
    opp, rv, zero
    arg1, ex, zero
    call cdr
    rst, rv, zero
    ; Fast path: every special-form symbol is interned before any user code
    ; runs, so they all sit below usr_sym_min. An operator at or above that
    ; boundary (a user-defined name) -- or any non-symbol -- is a function
    ; application, so we skip the whole dispatch chain for the common case.
    bge opp, usr_sym_min, ev_apply
    ; Special forms, hottest first: arithmetic and comparison dominate the
    ; inner loops of real programs, cond is next, then the structural forms.
    beq opp, sym_add,    ev_add
    beq opp, sym_sub,    ev_sub
    beq opp, sym_mul,    ev_mul
    beq opp, sym_div,    ev_div
    beq opp, sym_lt,     ev_lt
    beq opp, sym_numeq,  ev_numeq
    beq opp, sym_cond,   ev_condf
    beq opp, sym_car,    ev_car
    beq opp, sym_cdr,    ev_cdr
    beq opp, sym_cons,   ev_consf
    beq opp, sym_quote,  ev_quote
    beq opp, sym_atom,   ev_atom
    beq opp, sym_eq,     ev_eq
    beq opp, sym_mod,    ev_mod
    beq opp, sym_define, ev_define
    beq opp, sym_lambda, ev_lambda
    beq opp, sym_putc,   ev_putc
    jmp ev_apply

ev_quote:                          ; (quote X) -> X
    arg1, rst, zero
    call car
    rets

ev_lambda:                         ; (lambda ...) self-evaluates
    rv, ex, zero
    rets

ev_atom:                           ; (atom X) -> atom?(eval X)
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call do_atom
    rets

ev_car:                            ; (car X) -> car(eval X)
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call car
    rets

ev_cdr:                            ; (cdr X) -> cdr(eval X)
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call cdr
    rets

ev_eq:                             ; (eq A B) -> eq?(eval A, eval B)
    call eval2
    call do_eq
    rets

ev_consf:                          ; (cons A B) -> cons(eval A, eval B)
    call eval2
    call cons
    rets

ev_condf:                          ; (cond clauses...)
    ccls, rst, zero
    call evcond
    rets

ev_define:                         ; (define NAME E)
    arg1, rst, zero
    call car
    push dstk, rv                  ; save NAME
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval                      ; rv = value of E
    pop dstk, arg1                 ; arg1 = NAME
    push dstk, arg1                ; keep NAME to return
    arg2, rv, zero
    call cons                      ; rv = (NAME . value)
    arg1, rv, zero
    arg2, genv, zero
    call cons                      ; rv = new genv
    genv, rv, zero
    pop dstk, rv                   ; return value = NAME
    rets

; --- fixnum arithmetic / comparison ----------------------------------------

ev_add:
    call eval2
    call untag2
    bz numok, ev_numerr
    add nr, na, nb
    and nr, nr, mask30
    add rv, nr, fixtag
    rets
ev_sub:
    call eval2
    call untag2
    bz numok, ev_numerr
    sub nr, na, nb
    and nr, nr, mask30
    add rv, nr, fixtag
    rets
ev_mul:
    call eval2
    call untag2
    bz numok, ev_numerr
    ; `mul` is repeated addition that loops over its second operand, so a large
    ; (e.g. negative, sign-extended) operand would spin forever. Multiply the
    ; magnitudes, looping over the smaller, then reapply the sign.
    msa, zero, zero                ; sign flags (1 = negative)
    blt na, sign_bias, ev_mul_b
    msa, one, zero
ev_mul_b:
    msb, zero, zero
    blt nb, sign_bias, ev_mul_mag
    msb, one, zero
ev_mul_mag:
    abs na, na
    abs nb, nb
    ble nb, na, ev_mul_go          ; want the smaller magnitude as the loop count
    mov nr, na                     ; swap na <-> nb (nr is free scratch here)
    mov na, nb
    mov nb, nr
ev_mul_go:
    mul nr, na, nb                 ; loops nb (the smaller magnitude) times
    beq msa, msb, ev_mul_store     ; like signs -> non-negative product
    neg nr, nr
ev_mul_store:
    and nr, nr, mask30
    add rv, nr, fixtag
    rets
ev_div:
    call eval2
    call untag2
    bz numok, ev_numerr
    bz nb, ev_numerr               ; division by zero
    idiv nr, na, nb                ; signed, truncating toward zero
    and nr, nr, mask30
    add rv, nr, fixtag
    rets
ev_mod:
    call eval2
    call untag2
    bz numok, ev_numerr
    bz nb, ev_numerr
    imod nr, na, nb                ; signed remainder (sign of dividend)
    and nr, nr, mask30
    add rv, nr, fixtag
    rets
ev_numeq:                          ; (= A B)
    call eval2
    call untag2
    bz numok, ev_numerr
    beq na, nb, ev_num_t
    rv, zero, zero
    rets
ev_lt:                             ; (< A B)
    call eval2
    call untag2
    bz numok, ev_numerr
    blts na, nb, ev_num_t          ; signed compare
    rv, zero, zero
    rets
ev_num_t:
    rv, sym_t, zero
    rets
ev_numerr:
    set pptr, [str_err_num]
    call puts
    rv, zero, zero
    rets

ev_putc:                           ; (putc N) -- emit one character, return nil
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval                      ; rv = evaluated argument (a fixnum)
    sub pchr, rv, fixtag           ; payload -> pchr (low byte goes to UART)
    call putc
    rv, zero, zero
    rets

ev_apply:                          ; (f args...) -- function application
    push dstk, rst                 ; save arg expressions
    ex, opp, zero
    call eval                      ; rv = function value
    pop dstk, rst
    push dstk, rv                  ; save function
    elst, rst, zero
    call evlis                     ; rv = evaluated argument list
    argl, rv, zero
    pop dstk, fn
    call apply
    rets

; eval2: rst = (A B ...); evaluate A and B in cenv; arg1 = val A, arg2 = val B.
; The unevaluated B-expression and the evaluated A are kept on the data stack
; across the nested evals, so a collection there finds them.
eval2:
    enter
    arg1, rst, zero
    call cadr                      ; B expr
    push dstk, rv
    arg1, rst, zero
    call car                       ; A expr
    ex, rv, zero
    call eval                      ; rv = val A
    pop dstk, ex                   ; ex = B expr
    push dstk, rv                  ; save val A
    call eval                      ; rv = val B
    pop dstk, arg1                 ; arg1 = val A
    arg2, rv, zero                 ; arg2 = val B
    rets

; untag2: if arg1 and arg2 are both fixnums set na/nb to their (signed) values
; and numok = 1; otherwise numok = 0. The 30-bit payload is sign-extended to a
; full 32-bit two's-complement word so the host's signed ops (idiv/imod/blts)
; and plain add/sub/mul-of-low-bits all see the correct sign. Leaf.
untag2:
    numok, zero, zero
    blt arg1, fixtag, u2_no
    bge arg1, sign_bias, u2_no
    blt arg2, fixtag, u2_no
    bge arg2, sign_bias, u2_no
    sub na, arg1, fixtag           ; na = 30-bit payload in [0, 2^30)
    blt na, fsign, u2_a_done       ; bit 29 clear -> non-negative, keep as-is
    sub na, na, fixtag             ; sign-extend: na -= 2^30
u2_a_done:
    sub nb, arg2, fixtag
    blt nb, fsign, u2_b_done
    sub nb, nb, fixtag
u2_b_done:
    numok, one, zero
    retl
u2_no:
    retl

; evlis: evaluate each element of the list `elst` in `cenv`; rv = result list.
evlis:
    enter
    bz elst, el_nil
    arg1, elst, zero
    call cdr
    push dstk, rv                  ; save tail
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval                      ; rv = evaluated head
    pop dstk, elst                 ; elst = tail
    push dstk, rv                  ; save evaluated head
    call evlis                     ; rv = evaluated tail
    pop dstk, arg1                 ; arg1 = evaluated head
    arg2, rv, zero
    call cons
    rets
el_nil:
    rv, zero, zero
    rets

; evcond: walk the clause list `ccls`; evaluate the consequent of the first
; clause whose test is non-nil. rv = nil if no clause matches.
evcond:
    enter
ec_loop:
    bz ccls, ec_nil
    arg1, ccls, zero
    call car
    push dstk, rv                  ; save clause
    arg1, rv, zero
    call car
    ex, rv, zero
    push dstk, ccls                ; save clause list cursor
    call eval                      ; rv = test value
    pop dstk, ccls
    bnz rv, ec_hit
    drop dstk                      ; discard clause
    arg1, ccls, zero
    call cdr
    ccls, rv, zero
    jmp ec_loop
ec_hit:
    pop dstk, cclz                 ; cclz = matched clause
    arg1, cclz, zero
    call cadr                      ; consequent expression
    ex, rv, zero
    call eval
    rets
ec_nil:
    rv, zero, zero
    rets

; apply: apply function `fn` to argument list `argl`. The function must be a
; (lambda (params...) body) form; body is evaluated with params bound to args
; over the global environment.
apply:
    enter
    arg1, fn, zero
    call car
    bne rv, sym_lambda, ap_err
    arg1, fn, zero
    call caddr
    push dstk, rv                  ; save body
    arg1, fn, zero
    call cadr
    pks, rv, zero                  ; params
    pvs, argl, zero                ; args
    pbase, genv, zero
    call pairlis                   ; rv = extended environment
    push dstk, cenv                ; save current env
    cenv, rv, zero
    pop dstk, apold
    pop dstk, ex                   ; ex = body
    push dstk, apold
    call eval                      ; rv = body value
    pop dstk, cenv                 ; restore env
    rets
ap_err:
    set pptr, [str_err_fn]
    call puts
    rv, zero, zero
    rets

; pairlis: rv = ((k1.v1) (k2.v2) ... . pbase) pairing keys `pks` with values
; `pvs`, prepended onto the base environment `pbase`.
pairlis:
    enter
    bz pks, pl_base
    arg1, pks, zero
    call car
    push dstk, rv                  ; save key
    arg1, pvs, zero
    call car
    pv1, rv, zero                  ; value
    pop dstk, arg1                 ; arg1 = key
    arg2, pv1, zero
    call cons                      ; rv = (k . v)
    push dstk, rv                  ; save pair
    arg1, pks, zero
    call cdr
    pk2, rv, zero
    arg1, pvs, zero
    call cdr
    pv2, rv, zero
    pks, pk2, zero
    pvs, pv2, zero
    call pairlis                   ; rv = rest of environment
    pop dstk, arg1                 ; arg1 = pair
    arg2, rv, zero
    call cons
    rets
pl_base:
    rv, pbase, zero
    rets

; assoc: search the assoc list `asl` for a pair whose car is `ask`. On a hit,
; rv = the matching value and found = 1; otherwise rv = nil and found = 0.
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
