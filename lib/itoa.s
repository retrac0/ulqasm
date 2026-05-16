; itoa -- convert mem[pmv] (unsigned) to decimal digits in lib_digit0.
; Sets lib_digit_cnt. Caller runs puts to emit.

itoa:
    lib_digit_cnt, zero, zero
itoa_loop:
    beq pmv, zero, itoa_done
    pdig, zero, zero
itoa_mod:
    bge pmv, lib_const_10, itoa_sub
    jmp itoa_store
itoa_sub:
    sub pmv, pmv, lib_const_10
    inc pdig
    jmp itoa_mod
itoa_store:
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
    jmp itoa_loop
itoa_done:
    itoa0+3, ra, zero, itoa0
itoa0:
    zero, zero, zero, 0
