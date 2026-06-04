; lisp/safety.s -- shared bounds checks and depth limits. Part of lisp.s.

; valid_cons_tag: fwv must be a cons whose cell address lies in the live
; semispace [fromspace, heap_end). On failure, jmp raise (pptr = str_err_pair).
; Leaf if fwv is not a cons; otherwise may jmp raise.
valid_cons_tag:
    bncons fwv, vct_ok
    untag_cons fwa, fwv
    mov gtmp, fromspace
    blt fwa, gtmp, vct_bad
    mov gtmp, heap_end
    bge fwa, gtmp, vct_bad
vct_ok:
    retl
vct_bad:
    set pptr, [str_err_pair]
    jmp raise

; check_sym_arena: sym_count < SYMLIST_MAX and room for the name at sym_free.
; On failure, jmp raise (pptr = str_err_syms). Leaf.
check_sym_arena:
    bge sym_count, [SYMLIST_MAX], csa_fail
    srcp, nameptr, zero
csa_len:
    ld ich, srcp
    bz ich, csa_room
    inc srcp
    jmp csa_len
csa_room:
    sub ich, srcp, nameptr
    add ich, sym_free, ich
    inc ich
    bge ich, [SYMARENA_END], csa_fail
    retl
csa_fail:
    set pptr, [str_err_syms]
    jmp raise

; fixnum_in_range: nacc must fit the 30-bit signed payload before tag_fixnum.
; On failure, jmp read_err (caller must set pptr to str_err_num_range first).
fixnum_in_range:
    na, nacc, zero
    and ich, na, mask30
    blt ich, fsign, fir_ok
    bgt ich, [FIXNUM_MAX], fir_bad
fir_ok:
    retl
fir_bad:
    set pptr, [str_err_num_range]
    jmp read_err

; fixnum_acc_mul10: nacc = nacc*10 + digit in nchr; overflow -> read_err.
fixnum_acc_mul10:
fam_pos:
    bgt nacc, [FIXNUM_MAX_DIV10], fam_do_err
    mul nacc, nacc, [10]
    add ich, nacc, nchr
    bgt ich, [FIXNUM_MAX], fam_do_err
    nacc, ich, zero
    retl
fam_do_err:
    set pptr, [str_err_num_range]
    jmp read_err

; fixnum_acc_mul16: nacc = nacc*16 + digit in nchr; overflow -> read_err.
fixnum_acc_mul16:
    blt nacc, fsign, fah_pos
    mul ich, nacc, [16]
    add ich, ich, nchr
    bgt ich, [FIXNUM_MAX], fah_do_err
    nacc, ich, zero
    retl
fah_pos:
    bgt nacc, [FIXNUM_MAX_DIV16], fah_do_err
    mul nacc, nacc, [16]
    add ich, nacc, nchr
    bgt ich, [FIXNUM_MAX], fah_do_err
    nacc, ich, zero
    retl
fah_do_err:
    set pptr, [str_err_num_range]
    jmp read_err

; read_depth_enter: increment read_depth; at limit jmp read_err (pptr set by caller).
read_depth_enter:
    inc read_depth
    bgt read_depth, [READ_DEPTH_MAX], rde_fail
    retl
rde_fail:
    set pptr, [str_err_read_depth]
    jmp read_err

; read_depth_leave: decrement read_depth. Leaf.
read_depth_leave:
    dec read_depth
    retl

; print_depth_enter / print_depth_leave: same for print_rec nesting.
print_depth_enter:
    inc print_depth
    bgt print_depth, [PRINT_DEPTH_MAX], pde_fail
    retl
pde_fail:
    set pptr, [str_err_print_depth]
    jmp raise

print_depth_leave:
    dec print_depth
    retl
