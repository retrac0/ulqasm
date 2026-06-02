; lisp/engine.s -- the explicit-control evaluator: eval loop, combination
; dispatch, evlis, and the tail-application entry.
;
; eval is a subroutine (every non-tail subexpression is evaluated with
; `call eval`), but internally it is a LOOP. One `enter` frame is taken per
; invocation; tail positions re-enter the loop with `jmp eval_loop` and so do
; NOT grow the return stack. A proper tail call therefore runs in constant
; control-stack space -- the whole point of the re-architecture.
;
; Per-frame discipline:
;   * On entry we save the caller's `cenv` on the data stack (callee-saves).
;     Tail handlers are then free to overwrite `cenv` (let / lambda body) and
;     `jmp eval_loop` without restoring it; the single `eval_return` epilogue
;     restores it exactly once when the frame finally yields a value. This is
;     what makes every `call eval` environment-transparent, so non-tail handlers
;     need not juggle `cenv` themselves.
;   * `ex` is also pushed onto the (separate) backtrace stack for error context.
;   * Raw cells other than `cenv` (rst, opp, arg1, ...) are NOT preserved across
;     `call eval`; handlers that need them must still spill them to `dstk`.

; eval: evaluate expression `ex` in environment `cenv`; result in `rv`.
eval:
    enter
    push dstk, cenv                ; callee-save the caller's environment
    bge estk_sp, [ESTK_MAX], eval_loop
    add nptr, estk_base, estk_sp
    st nptr, ex
    inc estk_sp
eval_loop:
%ifeq LISP_DEBUG 1
    call debug_trace_eval
%endif
    bz ex, ev_nil
    bcons ex, ev_cons
    bfixc ex, ev_self
    ask, ex, zero                  ; symbol: look it up
    call lookup
    bnz found, eval_return
    set pptr, [str_err_unbound]
    jmp raise
ev_self:
    rv, ex, zero
    jmp eval_return
ev_nil:
    rv, zero, zero
    ; fall through to eval_return

; eval_return: the one per-frame epilogue. Pop the backtrace entry, restore the
; caller's environment, and return the value in `rv`.
eval_return:
    bz estk_sp, evr_no_estk
    dec estk_sp
evr_no_estk:
    pop dstk, cenv
    rets

ev_cons:
    arg1, ex, zero
    call car
    opp, rv, zero
    arg1, ex, zero
    call cdr
    rst, rv, zero
%include "dispatch.s"

; ev_apply: a combination `(op arg ...)` whose operator is not a special form.
; Operator and arguments are non-tail subexpressions; the call itself is a TAIL
; position, so we hand off to tail_apply (which jumps back into eval_loop).
ev_apply:
    push dstk, rst
    ex, opp, zero
    call eval                      ; evaluate the operator
    pop dstk, rst
    push dstk, rv                  ; save the function
    elst, rst, zero
    call evlis                     ; evaluate the arguments left-to-right
    argl, rv, zero
    pop dstk, fn
    jmp tail_apply                 ; TAIL: bind params, jmp eval_loop

; ev_applyprim: the `apply` primitive -- (apply f args). Also a tail call.
ev_applyprim:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval                      ; evaluate f
    push dstk, rv
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval                      ; evaluate the argument list
    pop dstk, fn
    argl, rv, zero
    jmp tail_apply                 ; TAIL

; evlis: evaluate each expression in elst; rv = list of values. Non-tail.
; `cenv` survives each `call eval` via eval's callee-save, so evlis needs no
; environment juggling of its own.
evlis:
    enter
    bz elst, el_nil
    arg1, elst, zero
    call cdr
    push dstk, rv
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, elst
    push dstk, rv
    call evlis
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets
el_nil:
    rv, zero, zero
    rets
