; lisp/debug.s -- optional diagnostic printing for the typed interpreter.
; Assemble with -DLISP_DEBUG=1 (see `make -C lisp debug`).
;
; When enabled:
;   * raise prints the innermost saved expression and stack depths
;   * (trace-on) / (trace-off) toggle eval tracing (>> lines on each eval entry)
;   * debug_raise_ctx warns when the return stack has collided with the data stack

%ifeq LISP_DEBUG 1

; debug_trace_eval: if trace_on, print ">> " and the current ex. Non-leaf.
debug_trace_eval:
    enter
    bz trace_on, dte_done
    set pptr, [str_dbg_eval]
    call puts
    pox, ex, zero
    call print_obj
    set pchr, ['\n']
    call putc
dte_done:
    rets

; debug_raise_ctx: print stack depths; warn on stack collision.
; Called from raise after the expression stack, before stacks are reset.
debug_raise_ctx:
    enter
    set pptr, [str_dbg_dstk]
    call puts
    sub dbg_depth, dstk_top, dstk
    pfv, dbg_depth, zero
    call put_uint
    set pptr, [str_dbg_rstk]
    call puts
    sub dbg_depth, rstk_top, rstk
    pfv, dbg_depth, zero
    call put_uint
    set pchr, ['\n']
    call putc
    ; Return stack descended to the data-stack band => overflow / corruption.
    ble rstk, dstk_top, drc_warn
    jmp drc_done
drc_warn:
    set pptr, [str_dbg_stk_warn]
    call puts
drc_done:
    rets

%endif
