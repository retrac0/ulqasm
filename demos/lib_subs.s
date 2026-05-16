; lib_subs.s -- leaf-call library routines (include after demo main).
;
; Stack push/pop/peek are inline macros in lib.s. Only mul/print live here.
; Label names avoid underscores (parsed as subtraction).

; lmul: lma = lma * lmb (unsigned), lmb cleared
lmul:
    mov lmi, lma
    lmp, zero, zero
lmul_loop:
    beq lmb, zero, lmul_done
    add lmp, lmp, lmi
    dec lmb
    jmp lmul_loop
lmul_done:
    mov lma, lmp
    lmb, zero, zero
    lmul0+3, ra, zero, lmul0
lmul0:
    zero, zero, zero, 0

; pint: print mem[pmv] as decimal followed by newline
pint:
    beq pmv, zero, pu_zero
    lib_digit_cnt, zero, zero
pu_extract:
    beq pmv, zero, pu_print
    pdig, zero, zero
pu_mod:
    bge pmv, lib_const_10, pu_sub
    jmp pu_store
pu_sub:
    sub pmv, pmv, lib_const_10
    inc pdig
    jmp pu_mod
pu_store:
    pidx, pmv, zero
    pmv, pdig, zero
    mov pdig, pidx
    pidx, lib_digit_cnt, zero
    add padr, pidx, pidx
    add padr, padr, padr
    add padr, padr, pidx
    tmp2, lib_digit_base, zero
    add padr, tmp2, padr
    $+4, padr, zero
    0, pdig, zero
    inc lib_digit_cnt
    jmp pu_extract
pu_print:
    pidx, zero, zero
pu_print_loop:
    bge pidx, lib_digit_cnt, pu_nl
    mov pdig, pidx
    add padr, pdig, pdig
    add padr, padr, padr
    add padr, padr, pdig
    tmp2, lib_digit_base, zero
    add padr, tmp2, padr
    puld0+1, padr, zero
puld0:
    pdig, 0, zero
    add pchr, pdig, lib_ascii_0
    uart_put pchr
    inc pidx
    jmp pu_print_loop
pu_zero:
    pchr, lib_ascii_0, zero
    uart_put pchr
pu_nl:
    pchr, lib_ascii_lf, zero
    uart_put pchr
    pint0+3, ra, zero, pint0
pint0:
    zero, zero, zero, 0
