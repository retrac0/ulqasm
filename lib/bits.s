; bits.s -- shifts and bitwise operations.
;
; Depends on lib/arith.s for pow2_table and udivmod (lshr/lsar call udivmod
; with divisor 2). lib/subs.s pulls arith.s in before bits.s.
;
; Cells used (defined in lib/core.s):
;   lba, lbb  -- inputs
;   lbr       -- result (for bitwise ops)
;   lbc       -- shift count
;   lbt       -- scratch: current bit value
;   ldi       -- loop index
;   tmps      -- scratch for table indexing
;   lsra      -- saved ra (lshr / lsar across the udivmod call)

; ===========================================================================
; Shifts
; ===========================================================================

; lshl: lba = lba << lbc.  Simple double-and-decrement loop.
lshl:
lshl_loop:
    bz lbc, lshl_done
    add lba, lba, lba
    dec lbc
    jmp lshl_loop
lshl_done:
    lshl_ret+3, ra, zero, lshl_ret
lshl_ret:
    zero, zero, zero, 0

; lshr: lba = lba >> lbc (unsigned). Each step divides by 2 via udivmod.
lshr:
    mov lsra, ra
lshr_loop:
    bz lbc, lshr_done
    mov lda, lba
    set ldb, [2]
    ra, zero, $+4, udivmod
    .word 0 - (lshr_after)
lshr_after:
    mov lba, ldq
    dec lbc
    jmp lshr_loop
lshr_done:
    mov ra, lsra
    lshr_ret+3, ra, zero, lshr_ret
lshr_ret:
    zero, zero, zero, 0

; lsar: lba = lba >> lbc (signed -- sign-extend each step).
lsar:
    mov lsra, ra
lsar_loop:
    bz lbc, lsar_done

    blt lba, sign_bias, lsar_pos     ; lba < 0x80000000 => non-negative
    jmp lsar_neg
lsar_pos:
    mov lda, lba
    set ldb, [2]
    ra, zero, $+4, udivmod
    .word 0 - (lsar_pos_after)
lsar_pos_after:
    mov lba, ldq
    jmp lsar_iter
lsar_neg:
    mov lda, lba
    set ldb, [2]
    ra, zero, $+4, udivmod
    .word 0 - (lsar_neg_after)
lsar_neg_after:
    add lba, ldq, sign_bias
lsar_iter:
    dec lbc
    jmp lsar_loop
lsar_done:
    mov ra, lsra
    lsar_ret+3, ra, zero, lsar_ret
lsar_ret:
    zero, zero, zero, 0

; ===========================================================================
; Bitwise: 32-iteration loop over pow2_table[0..31] from arith.s.
;
; At iteration ldi, lbt = pow2_table[ldi] is the current bit value.
; We probe lba and lbb: if the bit is set, subtract it (consuming) and note
; the bit was 1; then combine per the op and add to lbr if the result bit is 1.
; ===========================================================================

; lband: lbr = lba AND lbb
lband:
    lbr, zero, zero
    ldi, zero, zero
band_loop:
    bge ldi, [32], band_done
    add tmps, [pow2_table], ldi
    band_ld+1, tmps, zero
band_ld:
    lbt, 0, zero

    blt lba, lbt, band_a0
    sub lba, lba, lbt
    blt lbb, lbt, band_next
    sub lbb, lbb, lbt
    add lbr, lbr, lbt
    jmp band_next
band_a0:
    blt lbb, lbt, band_next
    sub lbb, lbb, lbt
band_next:
    inc ldi
    jmp band_loop
band_done:
    band_ret+3, ra, zero, band_ret
band_ret:
    zero, zero, zero, 0

; lbor: lbr = lba OR lbb
lbor:
    lbr, zero, zero
    ldi, zero, zero
or_loop:
    bge ldi, [32], or_done
    add tmps, [pow2_table], ldi
    or_ld+1, tmps, zero
or_ld:
    lbt, 0, zero

    blt lba, lbt, or_a0
    sub lba, lba, lbt
    add lbr, lbr, lbt
    blt lbb, lbt, or_next
    sub lbb, lbb, lbt
    jmp or_next
or_a0:
    blt lbb, lbt, or_next
    sub lbb, lbb, lbt
    add lbr, lbr, lbt
or_next:
    inc ldi
    jmp or_loop
or_done:
    or_ret+3, ra, zero, or_ret
or_ret:
    zero, zero, zero, 0

; lbxor: lbr = lba XOR lbb
lbxor:
    lbr, zero, zero
    ldi, zero, zero
xor_loop:
    bge ldi, [32], xor_done
    add tmps, [pow2_table], ldi
    xor_ld+1, tmps, zero
xor_ld:
    lbt, 0, zero

    blt lba, lbt, xor_a0
    sub lba, lba, lbt
    blt lbb, lbt, xor_a1b0
    sub lbb, lbb, lbt
    jmp xor_next
xor_a1b0:
    add lbr, lbr, lbt
    jmp xor_next
xor_a0:
    blt lbb, lbt, xor_next
    sub lbb, lbb, lbt
    add lbr, lbr, lbt
xor_next:
    inc ldi
    jmp xor_loop
xor_done:
    xor_ret+3, ra, zero, xor_ret
xor_ret:
    zero, zero, zero, 0
