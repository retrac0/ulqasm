; lisp/repl.s -- program entry and the read/eval/print loop. Part of lisp.s.

.org 0x200

main:
    add heap_end, fromspace, semisize   ; arm the allocator before any cons
    call init_syms
repl_loop:
    call nextns                    ; skip whitespace/blank lines, refilling input
    bnz deof, repl_quit            ; no more input
    cenv, genv, zero
    call read_expr
    ex, rv, zero
    call eval
    pox, rv, zero
    call print_obj
    set pchr, ['\n']
    call putc
    jmp repl_loop
repl_quit:
    halt

; raise: report a runtime error and abandon the current evaluation. Prints the
; message at `pptr` (e.g. str_err_num), then unwinds straight back to the REPL
; top instead of letting a half-finished computation return junk. Both stacks
; are reset to empty: this discards the abandoned return frames AND clears any
; live values still parked on the data stack -- important because the data
; stack is a GC root, so leaving them would keep garbage reachable. The global
; environment, symbol table, and reader position are untouched, so the session
; continues with the next form. Does not return (entered via `jmp`).
raise:
    call puts
    mov dstk, dstk_top
    mov rstk, rstk_top
    jmp repl_loop
