; lisp/primitives.s -- cons-cell access primitives. Part of lisp.s.
; ===========================================================================
; Cons-cell primitives
; ===========================================================================

; car: rv = car(arg1); error if arg1 is not a cons.
car:
    bcons arg1, car_do
    set pptr, [str_err_pair]
    jmp raise
car_do:
    untag_cons car_addr, arg1
    ld rv, car_addr
    retl

; cdr: rv = cdr(arg1); error if arg1 is not a cons.
cdr:
    bcons arg1, cdr_do
    set pptr, [str_err_pair]
    jmp raise
cdr_do:
    untag_cons cdr_addr, arg1
    inc cdr_addr
    ld rv, cdr_addr
    retl

; cadr / caddr / cadddr helpers.
cadr:
    enter
    call cdr
    arg1, rv, zero
    call car
    rets
caddr:
    enter
    call cdr
    arg1, rv, zero
    call cdr
    arg1, rv, zero
    call car
    rets
cadddr:
    enter
    call cdr
    arg1, rv, zero
    call cdr
    arg1, rv, zero
    call cdr
    arg1, rv, zero
    call car
    rets
cddr:
    enter
    call cdr
    arg1, rv, zero
    call cdr
    rets
caar:
    enter
    call car
    arg1, rv, zero
    call car
    rets
cdar:
    enter
    call car
    arg1, rv, zero
    call cdr
    rets
cdddr:
    enter
    call cdr
    arg1, rv, zero
    call cdr
    arg1, rv, zero
    call cdr
    rets

; do_true: rv = true
do_true:
    rv, sym_true, zero
    retl

; do_false: rv = nil
do_false:
    rv, zero, zero
    retl

; do_eq: rv = true if arg1 == arg2 (identity), else nil.
do_eq:
    beq arg1, arg2, do_true
    jmp do_false

; do_pair: rv = true if arg1 is a cons, else nil.
do_pair:
    bcons arg1, do_true
    jmp do_false

; do_null: rv = true if arg1 is nil, else nil.
do_null:
    bz arg1, do_true
    jmp do_false

; do_not: rv = true iff arg1 is nil.
do_not:
    bz arg1, do_true
    jmp do_false

; do_fixnum: rv = true if arg1 is a fixnum.
do_fixnum:
    bnfix arg1, do_false
    jmp do_true

; do_zero: rv = true if arg1 is fixnum 0.
do_zero:
    bnfix arg1, do_false
    sub na, arg1, fixtag
    bnz na, do_false
    jmp do_true

; do_listq: rv = true if arg1 is a proper list.
do_listq:
    enter
    gtmp, zero, zero
    bz arg1, dl_true
dl_loop:
    bz arg1, dl_true
    bcons arg1, dl_pair
    jmp dl_false
dl_pair:
    inc gtmp
    bgt gtmp, [semisize], dl_false
    arg1, arg1, zero
    call cdr
    arg1, rv, zero
    jmp dl_loop
dl_true:
    rv, sym_true, zero
    rets
dl_false:
    rv, zero, zero
    rets

; set_cdr: arg1 = pair, arg2 = new cdr; mutates the pair in place.
set_cdr:
    enter
    bcons arg1, sc_do
    set pptr, [str_err_pair]
    jmp raise
sc_do:
    untag_cons cdr_addr, arg1
    inc cdr_addr
    st cdr_addr, arg2
    rv, arg2, zero
    rets
