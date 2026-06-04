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
    add padr, lib_digit_base, pidx ; &digit[pidx]
    ld pdig, padr                  ; pdig = digit[pidx]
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

; print_obj: write a readable representation of object `pox` to the UART. This
; is the public entry: it arms a fresh output budget (PRINT_BUDGET objects) and
; defers to the recursive worker `print_rec`. The budget guarantees termination
; on cyclic structures (a self-referential cons, or a closure that captures its
; own global environment) and on pathologically large data: the excess is
; elided with a trailing "...".
print_obj:
    enter
    print_depth, zero, zero
    set print_left, [PRINT_BUDGET]
    call print_rec
    rets

; print_rec: the recursive worker. Each object printed spends one unit of the
; shared `print_left` budget; when it is exhausted we emit "..." and stop
; descending. po_loop also re-checks the budget so a long (or cyclic) spine is
; truncated rather than walked forever.
print_rec:
    enter
    inc print_depth
    bgt print_depth, [PRINT_DEPTH_MAX], po_depth_err
    ble print_left, zero, po_trunc
    dec print_left
    bz pox, po_nil
    bcons pox, po_cons
    bfixc pox, po_fix              ; fixnum
    add pptr, pox, ram_base        ; symbol value is an arena offset; +RAM_BASE -> name address
    call puts
    dec print_depth
    rets
po_depth_err:
    set pptr, [str_err_print_depth]
    jmp raise
po_trunc:
    set pptr, [s_ellipsis]
    call puts
    dec print_depth
    rets
po_fix:
    sub pfv, pox, fixtag           ; 30-bit payload
    blt pfv, fsign, po_fix_mag     ; bit 29 clear -> non-negative
    set pchr, ['-']
    call putc
    neg pfv, pfv                   ; magnitude = (-payload) mod 2^30
    and pfv, pfv, mask30
po_fix_mag:
    call put_uint
    dec print_depth
    rets
po_nil:
    set pptr, [s_nil]
    call puts
    dec print_depth
    rets
po_cons:
    set pchr, ['(']
    call putc
    pocur, pox, zero
po_loop:
    arg1, pocur, zero
    call car
    push dstk, pocur
    pox, rv, zero
    call print_rec
    pop dstk, pocur
    arg1, pocur, zero
    call cdr
    pod, rv, zero
    bz pod, po_close
    bcons pod, po_more
    set pchr, [' ']                ; improper list: " . "
    call putc
    set pchr, ['.']
    call putc
    set pchr, [' ']
    call putc
    pox, pod, zero
    call print_rec
    jmp po_close
po_more:
    ble print_left, zero, po_elide ; budget gone: stop walking the spine
    set pchr, [' ']
    call putc
    pocur, pod, zero
    jmp po_loop
po_elide:
    set pchr, [' ']
    call putc
    set pptr, [s_ellipsis]
    call puts
po_close:
    set pchr, [')']
    call putc
    dec print_depth
    rets
