; arith.s -- integer multiplication and division.
;
; lmul    -- unsigned multiply (repeated add).
; udivmod -- unsigned divide (binary long division).
; idivmod -- signed divide on top of udivmod.
;
; udivmod is driven by a pow2_table that's also shared with lib/bits.s;
; arith.s defines it.
;
; Cells used (defined in lib/core.s):
;   lma, lmb, lmi, lmp  -- multiply inputs/scratch/product
;   lda, ldb            -- division inputs (dividend, divisor)
;   ldq, ldr            -- division outputs (quotient, remainder)
;   ldi                 -- division loop index
;   lbt                 -- scratch: current bit value (= pow2_table[ldi])
;   tmps                -- scratch for table indexing
;   idsa, idsb, idra    -- private to idivmod (sign flags + saved ra)
;
; Each routine is self-contained except for idivmod, which calls udivmod
; and saves ra in idra across the call.

; --- lmul: lma = lma * lmb (unsigned, mod 2^32), lmb cleared ------------
;
; Binary shift-and-add: walk lmb's bits MSB-first via pow2_table (the same
; table udivmod uses). Each step shifts the accumulator left one place and adds
; the multiplicand when the corresponding bit of lmb is set. This is O(32)
; regardless of operand size -- unlike a repeated-addition loop, whose cost is
; the magnitude of an operand. The result (mod 2^32) is identical.

lmul:
    lmp, zero, zero                ; product accumulator
    lmi, zero, zero                ; bit index 0..31
lmul_loop:
    bge lmi, [32], lmul_done
    add tmps, [pow2_table], lmi
    lmul_ld+1, tmps, zero
lmul_ld:
    lbt, 0, zero                   ; lbt = pow2_table[lmi] = 2^(31-lmi)
    add lmp, lmp, lmp              ; accumulator <<= 1
    blt lmb, lbt, lmul_skip        ; top remaining bit of lmb clear?
    sub lmb, lmb, lbt              ; clear it
    add lmp, lmp, lma              ; and add the multiplicand
lmul_skip:
    inc lmi
    jmp lmul_loop
lmul_done:
    mov lma, lmp
    lmul0+3, ra, zero, lmul0
lmul0:
    zero, zero, zero, 0

; --- pow2 table: 32-bit power-of-two values from MSB to LSB, plus 0 ------
; Walked by udivmod and by the routines in lib/bits.s. pow2_table[i] is
; 2^(31-i) for i in 0..31; pow2_table[32] is 0.

pow2_table:
    .word 0x80000000, 0x40000000, 0x20000000, 0x10000000
    .word 0x08000000, 0x04000000, 0x02000000, 0x01000000
    .word 0x00800000, 0x00400000, 0x00200000, 0x00100000
    .word 0x00080000, 0x00040000, 0x00020000, 0x00010000
    .word 0x00008000, 0x00004000, 0x00002000, 0x00001000
    .word 0x00000800, 0x00000400, 0x00000200, 0x00000100
    .word 0x00000080, 0x00000040, 0x00000020, 0x00000010
    .word 0x00000008, 0x00000004, 0x00000002, 0x00000001
    .word 0x00000000

; --- udivmod: lda / ldb  ->  ldq (quotient), ldr (remainder) -------------
;
; Standard restoring division, MSB-first. At iteration ldi=0..31:
;   pow2_table[ldi] is simultaneously
;     (a) the value of the current bit of the dividend, and
;     (b) the contribution to the quotient if R >= D after that bit shifts in.
;   So one table lookup feeds both halves.

udivmod:
    ldq, zero, zero
    ldr, zero, zero
    ldi, zero, zero
udm_loop:
    bge ldi, [32], udm_done

    add tmps, [pow2_table], ldi
    udm_ld+1, tmps, zero
udm_ld:
    lbt, 0, zero

    add ldr, ldr, ldr

    blt lda, lbt, udm_no_a
    sub lda, lda, lbt
    inc ldr
udm_no_a:

    blt ldr, ldb, udm_no_q
    sub ldr, ldr, ldb
    add ldq, ldq, lbt
udm_no_q:

    inc ldi
    jmp udm_loop
udm_done:
    udm_ret+3, ra, zero, udm_ret
udm_ret:
    zero, zero, zero, 0

; --- idivmod: signed division with truncation toward zero -----------------
;
; Quotient sign = sign(lda) XOR sign(ldb).
; Remainder sign = sign(lda) (so that lda == ldq*ldb + ldr with |ldr|<|ldb|).

idivmod:
    mov idra, ra

    idsa, zero, zero
    blt lda, sign_bias, ida_pos
    idsa, one, zero
    neg lda, lda
ida_pos:

    idsb, zero, zero
    blt ldb, sign_bias, idb_pos
    idsb, one, zero
    neg ldb, ldb
idb_pos:

    ra, zero, $+4, udivmod
    .word 0 - (idiv_after)
idiv_after:

    beq idsa, idsb, idiv_q_done
    neg ldq, ldq
idiv_q_done:

    bz idsa, idiv_r_done
    neg ldr, ldr
idiv_r_done:

    mov ra, idra
    idiv_ret+3, ra, zero, idiv_ret
idiv_ret:
    zero, zero, zero, 0
