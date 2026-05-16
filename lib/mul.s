; lmul -- lma = lma * lmb (unsigned), lmb cleared.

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
