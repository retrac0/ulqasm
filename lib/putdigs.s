; putdigs -- print the decimal digit buffer (set up by itoa) plus a newline.
; Walks lib_digit0..lib_digit[lib_digit_cnt-1] in reverse, mapping each
; cell's 0..9 value to ASCII via lib_ascii_0, and ends with LF.
;
; Used by the `print` macro in lib/core.s. Saves ra around each putc call.

putdigs:
    beq lib_digit_cnt, zero, pd_zero
    pidx, lib_digit_cnt, zero
    dec pidx
pd_loop:
    mov pdig, pidx
    tmp2, lib_digit_base, zero
    add padr, tmp2, pdig        ; padr = lib_digit0 + pidx (1× stride)
    pd_ld0+1, padr, zero
pd_ld0:
    pdig, 0, zero
    add pchr, pdig, lib_ascii_0
    tmp1, ra, zero
    ra, zero, $+4, putc
    .word 0 - (pd1)
pd1:
    ra, tmp1, zero
    beq pidx, zero, pd_nl
    dec pidx
    jmp pd_loop
pd_zero:
    pchr, lib_ascii_0, zero
    tmp1, ra, zero
    ra, zero, $+4, putc
    .word 0 - (pd2)
pd2:
    ra, tmp1, zero
pd_nl:
    pchr, lib_ascii_lf, zero
    tmp1, ra, zero
    ra, zero, $+4, putc
    .word 0 - (pd3)
pd3:
    ra, tmp1, zero
    pd_ret+3, ra, zero, pd_ret
pd_ret:
    zero, zero, zero, 0
