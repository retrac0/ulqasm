; lisp/primops.s -- evaluate-then-call primitives (do_* and list ops).

EVAL_UNARY1 ev_pair,  do_pair
EVAL_UNARY1 ev_null,  do_null
EVAL_UNARY1 ev_not,   do_not
EVAL_UNARY1 ev_listq, do_listq
EVAL_UNARY1 ev_zero,  do_zero
EVAL_UNARY1 ev_fixnum, do_fixnum

; cadr / caddr / cadddr / cddr -- the assembly compositions in primitives.s,
; exposed as primitives (operator position only) so the prelude need not build
; them from car/cdr. Each evaluates its one argument, then calls the subroutine.
EVAL_UNARY1 ev_cadr,   cadr
EVAL_UNARY1 ev_caddr,  caddr
EVAL_UNARY1 ev_cadddr, cadddr
EVAL_UNARY1 ev_cddr,   cddr
EVAL_UNARY1 ev_caar,   caar
EVAL_UNARY1 ev_cdar,   cdar
EVAL_UNARY1 ev_cdddr,  cdddr

ev_integer:
    jmp ev_fixnum
ev_exactinteger:
    jmp ev_fixnum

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

ev_setcdrbangf:
    call eval2
    call set_cdr
    ev_rets
