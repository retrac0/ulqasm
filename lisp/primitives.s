; lisp/primitives.s -- cons-cell access primitives. Part of lisp.s.
; ===========================================================================
; Cons-cell primitives
; ===========================================================================

; car: rv = car(arg1), or nil if arg1 is not a cons.
car:
    bcons arg1, car_do
    rv, zero, zero
    retl
car_do:
    untag_cons car_addr, arg1
    ld rv, car_addr
    retl

; cdr: rv = cdr(arg1), or nil if arg1 is not a cons.
cdr:
    bcons arg1, cdr_do
    rv, zero, zero
    retl
cdr_do:
    untag_cons cdr_addr, arg1
    inc cdr_addr
    ld rv, cdr_addr
    retl

; cadr / caddr helpers.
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

; do_eq: rv = t if arg1 == arg2 (identity), else nil.
do_eq:
    beq arg1, arg2, eq_yes
    rv, zero, zero
    retl
eq_yes:
    rv, sym_t, zero
    retl

; do_atom: rv = t if arg1 is an atom (not a cons), else nil. Fixnums, symbols,
; and nil all have the high bit clear, so all count as atoms.
do_atom:
    bcons arg1, at_no
    rv, sym_t, zero
    retl
at_no:
    rv, zero, zero
    retl
