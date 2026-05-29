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
    set pchr, [CH_LF]
    call putc
    jmp repl_loop
repl_quit:
    halt
