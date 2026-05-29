; lisp/printer.s -- the writer (print_obj, put_uint). Part of lisp.s.
; ===========================================================================
; The printer
; ===========================================================================

; put_uint: print mem[pfv] as unsigned decimal with NO trailing newline (unlike
; the library `print`/putdigs, which always append LF). Uses itoa to fill the
; digit buffer, then walks it most-significant-first. Non-leaf.
put_uint:
    enter
    mov pmv, pfv
    call itoa
    beq lib_digit_cnt, zero, pu_zero
    pidx, lib_digit_cnt, zero
    dec pidx
pu_loop:
    mov pdig, pidx
    tmp2, lib_digit_base, zero
    add padr, tmp2, pdig
    pu_ld+1, padr, zero
pu_ld:
    pdig, 0, zero
    add pchr, pdig, lib_ascii_0
    call putc
    beq pidx, zero, pu_done
    dec pidx
    jmp pu_loop
pu_zero:
    pchr, lib_ascii_0, zero
    call putc
pu_done:
    rets

; print_obj: write a readable representation of object `pox` to the UART.
print_obj:
    enter
    bz pox, po_nil
    bge pox, sign_bias, po_cons
    bge pox, fixtag, po_fix        ; fixnum
    pptr, pox, zero                ; symbol: name address is the symbol
    call puts
    rets
po_fix:
    sub pfv, pox, fixtag           ; 30-bit payload
    blt pfv, fsign, po_fix_mag     ; bit 29 clear -> non-negative
    set pchr, [45]                 ; '-'
    call putc
    neg pfv, pfv                   ; magnitude = (-payload) mod 2^30
    and pfv, pfv, mask30
po_fix_mag:
    call put_uint
    rets
po_nil:
    set pptr, [s_nil]
    call puts
    rets
po_cons:
    set pchr, [40]                 ; '('
    call putc
    pocur, pox, zero
po_loop:
    arg1, pocur, zero
    call car
    push dstk, pocur
    pox, rv, zero
    call print_obj
    pop dstk, pocur
    arg1, pocur, zero
    call cdr
    pod, rv, zero
    bz pod, po_close
    bge pod, sign_bias, po_more
    set pchr, [32]                 ; improper list: " . "
    call putc
    set pchr, [46]
    call putc
    set pchr, [32]
    call putc
    pox, pod, zero
    call print_obj
    jmp po_close
po_more:
    set pchr, [32]                 ; ' '
    call putc
    pocur, pod, zero
    jmp po_loop
po_close:
    set pchr, [41]                 ; ')'
    call putc
    rets
