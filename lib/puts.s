; puts -- emit a null-terminated string via the UART.
;
; Strings live as one ASCII byte per word with a trailing 0 sentinel.
; Use `.strz "..."` to produce that layout. Caller pattern:
;
;     set pptr, [banner]      ; pptr = address of the string
;     call puts
;     ...
;     banner: .strz "hello\n"
;
; Cells used: `pptr` (current char address, advanced as we walk the string)
; and `psra` (saved ra around the inner putc call).

pptr:   .word 0
psra:   .word 0

puts:
    psra, ra, zero
ps_loop:
    ps_ld+1, pptr, zero
ps_ld:
    pchr, 0, zero
    bz pchr, ps_done
    ra, zero, $+4, putc
    .word 0 - (ps_after)
ps_after:
    inc pptr
    jmp ps_loop
ps_done:
    ra, psra, zero
    ps_ret+3, ra, zero, ps_ret
ps_ret:
    zero, zero, zero, 0
