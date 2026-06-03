; lisp/num.s -- binary fixnum evaluation (eval2, untag2, arithmetic).

; eval2: evaluate (op a b) operands from rst into arg1, arg2.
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

; untag2: require fixnums in arg1, arg2; set na, nb; numok = 1 on success.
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

; --- arithmetic -------------------------------------------------------------

; ev_add: () => 0, (x) => x, (x y) => eval2, (x y z ...) => left fold
ev_add:
    bz rst, ev_add_zero
    push dstk, rst
    arg1, rst, zero
    call cdr
    bz rv, ev_add_unary
    arg1, rv, zero
    call cdr
    bz rv, ev_add_binary
    na, zero, zero
    jmp ev_add_loop
ev_add_zero:
    tag_fixnum rv, zero
    ev_rets
ev_add_unary:
    pop dstk, rst
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    bnfix arg1, ev_numerr
    sub na, arg1, fixtag
    blt na, fsign, ev_add_unary_done
    sub na, na, fixtag
ev_add_unary_done:
    tag_fixnum rv, na
    ev_rets
ev_add_binary:
    pop dstk, rst
    call eval2
    call untag2
    bz numok, ev_numerr
    add nr, na, nb
    tag_fixnum rv, nr
    ev_rets
ev_add_loop:
    pop dstk, elst
    bz elst, ev_add_done
    push dstk, elst
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    bnfix arg1, ev_numerr
    sub nb, arg1, fixtag
    blt nb, fsign, ev_add_mag
    sub nb, nb, fixtag
ev_add_mag:
    add nr, na, nb
    na, nr, zero
    pop dstk, elst
    arg1, elst, zero
    call cdr
    push dstk, rv
    jmp ev_add_loop
ev_add_done:
    tag_fixnum rv, na
    ev_rets
ev_sub:
    call eval2
    call untag2
    bz numok, ev_numerr
    sub nr, na, nb
    tag_fixnum rv, nr
    ev_rets
; ev_mul: () => 1, (x) => x, (x y) => eval2, (x y z ...) => left fold
ev_mul:
    bz rst, ev_mul_one
    push dstk, rst
    arg1, rst, zero
    call cdr
    bz rv, ev_mul_unary
    arg1, rv, zero
    call cdr
    bz rv, ev_mul_binary
    na, one, zero
    jmp ev_mul_loop
ev_mul_one:
    tag_fixnum rv, one
    ev_rets
ev_mul_unary:
    pop dstk, rst
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    bnfix arg1, ev_numerr
    sub na, arg1, fixtag
    blt na, fsign, ev_mul_unary_done
    sub na, na, fixtag
ev_mul_unary_done:
    tag_fixnum rv, na
    ev_rets
ev_mul_binary:
    pop dstk, rst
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
ev_mul_loop:
    pop dstk, elst
    bz elst, ev_mul_done
    push dstk, elst
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call ev_mul_abs_arg
    mul nr, na, nb
    beq msa, msb, ev_mul_acc
    neg nr, nr
ev_mul_acc:
    na, nr, zero
    pop dstk, elst
    arg1, elst, zero
    call cdr
    push dstk, rv
    jmp ev_mul_loop
ev_mul_done:
    tag_fixnum rv, na
    ev_rets
ev_mul_abs_arg:
    bnfix arg1, ev_numerr
    sub nb, arg1, fixtag
    blt nb, fsign, ev_mul_arg_done
    sub nb, nb, fixtag
ev_mul_arg_done:
    msa, zero, zero
    blt nb, sign_bias, ev_mul_arg_ret
    msa, one, zero
ev_mul_arg_ret:
    msb, zero, zero
    blt na, sign_bias, ev_mul_arg_mag
    msb, one, zero
ev_mul_arg_mag:
    abs nb, nb
    abs na, na
    ble na, nb, ev_mul_arg_go
    mov nr, na
    mov na, nb
    mov nb, nr
ev_mul_arg_go:
    retl
ev_div:
    call eval2
    call untag2
    bz numok, ev_numerr
    bz nb, ev_numerr
    idiv nr, na, nb
    tag_fixnum rv, nr
    ev_rets
ev_quotient:
    jmp ev_div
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
ev_modulo:
    call eval2
    call untag2
    bz numok, ev_numerr
    bz nb, ev_numerr
    imod nr, na, nb
    bz nr, ev_mod_store
    ; adjust toward divisor sign when remainder and divisor signs differ
    blt nb, zero, ev_mod_dneg
    blt nr, zero, ev_mod_adj
    jmp ev_mod_store
ev_mod_dneg:
    bge nr, zero, ev_mod_adj
    jmp ev_mod_store
ev_mod_adj:
    add nr, nr, nb
ev_mod_store:
    tag_fixnum rv, nr
    ev_rets

; --- comparisons (rv = true / nil) --------------------------------------------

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
    rv, sym_true, zero
    ev_rets
ev_numerr:
    set pptr, [str_err_num]
    jmp raise
