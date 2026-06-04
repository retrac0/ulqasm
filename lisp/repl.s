; lisp/repl.s -- program entry and the read/eval/print loop. Part of lisp.s.

.org 0x200

main:
    add heap_end, fromspace, semisize   ; arm the allocator before any cons
    call init_syms
    estk_sp, zero, zero
    denv, zero, zero
    gstk, zero, zero
    dlim, zero, zero
repl_loop:
    bnz lisp_reader_on, repl_lisp_read
    call nextns                    ; bootstrap: asm reader skips ws/blank lines
    bnz deof, repl_quit            ; no more input
    cenv, genv, zero
    call read_expr                 ; rv = next form
    jmp repl_have_form
repl_lisp_read:
    cenv, genv, zero
    arg1, sym_read, zero
    arg2, zero, zero
    call cons                      ; build the form (read)
    ex, rv, zero
    call eval                      ; run the Lisp reader -> next datum / eof object
    beq rv, sym_eof, repl_quit
repl_have_form:
    ex, rv, zero
    cenv, genv, zero
    call eval
    pox, rv, zero
    call print_obj
    set pchr, ['\n']
    call putc
    jmp repl_loop
repl_quit:
    halt

; stack_overflow: push/enter detected an exhausted stack.
stack_overflow:
    set pptr, [str_err_stk]
    jmp raise

; print_expr_stack: print every expression on the eval stack (outermost first).
print_expr_stack:
    enter
    bgt estk_sp, [ESTK_MAX], pes_done
    bz estk_sp, pes_done
    estk_i, zero, zero
pes_loop:
    bge estk_i, estk_sp, pes_done
    set pptr, [str_expr_at]
    call puts
    add nptr, estk_base, estk_i
    ld pox, nptr
    call print_obj
    set pchr, ['\n']
    call putc
    inc estk_i
    jmp pes_loop
pes_done:
    rets

; raise: report a runtime error and abandon the current evaluation. Prints the
; message at `pptr` (e.g. str_err_num), then unwinds straight back to the REPL
; top instead of letting a half-finished computation return junk. The global
; environment, symbol table, and reader position are untouched, so the session
; continues with the next form. Does not return (entered via `jmp`).
;
; Both stacks are reset to empty BEFORE the error reporter runs. raise is a
; non-local unwind, so the abandoned computation's data-stack roots are dropped
; here regardless (clearing them also keeps no garbage reachable for the GC).
; Reclaiming up front is what makes `raise` safe when a STACK OVERFLOW is exactly
; what brought us here: otherwise puts / print_expr_stack would `enter` onto the
; already-full stack, re-trigger stack_overflow, jmp back to raise, and loop
; forever. The backtrace stack (estk) is kept until after it is printed.
raise:
    estk_sp, zero, zero
    mov dstk, dstk_top
    mov rstk, rstk_top
    call puts
%ifeq LISP_SAFE 1
    call print_expr_stack
%endif
%ifeq LISP_DEBUG 1
    call debug_raise_ctx
%endif
    bz gstk, raise_plain
raise_guard:
    call dispatch_signal
    pox, rv, zero
    call print_obj
    set pchr, ['\n']
    call putc
    mov dstk, dstk_top
    mov rstk, rstk_top
    jmp repl_loop
raise_plain:
    jmp repl_loop
