; itoa -- convert mem[pmv] (unsigned) to decimal digits in lib_digit0.
; Sets lib_digit_cnt. Caller runs puts to emit.
;
; Replaces the original O(value/10) repeated-subtraction loop with a call to
; udivmod, making each digit extraction O(1) regardless of magnitude.

itoa_ra: .word 0    ; saved ra (itoa calls udivmod internally)

itoa:
    itoa_ra, ra, zero           ; save ra
    lib_digit_cnt, zero, zero   ; digit count = 0
itoa_loop:
    beq pmv, zero, itoa_done

    mov lda, pmv
    ldb, lib_const_10, zero     ; ldb = 10
    ra, zero, $+4, udivmod
    .word 0 - (itoa_cont)
itoa_cont:
    mov pmv, ldq                ; pmv = quotient for next iteration
    pdig, ldr, zero             ; pdig = remainder = digit 0..9

    pidx, lib_digit_cnt, zero
    tmp2, lib_digit_base, zero
    add padr, tmp2, pidx        ; padr = lib_digit0 + lib_digit_cnt
    $+4, padr, zero
    0, pdig, zero               ; mem[padr] = digit

    inc lib_digit_cnt
    jmp itoa_loop
itoa_done:
    ra, itoa_ra, zero           ; restore ra
    itoa0+3, ra, zero, itoa0
itoa0:
    zero, zero, zero, 0
