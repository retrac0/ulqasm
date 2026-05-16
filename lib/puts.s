; puts -- print decimal digits from lib_digit0 and a newline via putc.
; Saves ra around each putc (leaf calls overwrite ra).

puts:
    beq lib_digit_cnt, zero, ps_zero
    pidx, lib_digit_cnt, zero
    dec pidx
ps_loop:
    mov pdig, pidx
    add padr, pdig, pdig
    add padr, padr, padr
    add padr, padr, pdig
    tmp2, lib_digit_base, zero
    add padr, tmp2, padr
    psld0+1, padr, zero
psld0:
    pdig, 0, zero
    add pchr, pdig, lib_ascii_0
    tmp1, ra, zero
    ra, zero, $+4, putc
    .word 0 - (ps1)
ps1:
    ra, tmp1, zero
    beq pidx, zero, ps_nl
    dec pidx
    jmp ps_loop
ps_zero:
    pchr, lib_ascii_0, zero
    tmp1, ra, zero
    ra, zero, $+4, putc
    .word 0 - (ps2)
ps2:
    ra, tmp1, zero
ps_nl:
    pchr, lib_ascii_lf, zero
    tmp1, ra, zero
    ra, zero, $+4, putc
    .word 0 - (ps3)
ps3:
    ra, tmp1, zero
    puts0+3, ra, zero, puts0
puts0:
    zero, zero, zero, 0
