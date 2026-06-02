; lisp/macros.s -- shared evaluator macros (include after types.s).
; The including module must define eval, eval_loop, eval_return, and ev_cons.
;
; Tail-call model (see Architecture.md): `eval` runs as an explicit-control
; loop. A handler that produces a *value* ends with `ev_rets`, which jumps to
; `eval_return` (the single per-frame epilogue: pop the backtrace stack, restore
; the caller's `cenv`, `rets`). A handler whose result is the value of a
; *subexpression in tail position* instead sets `ex` (and `cenv`) and
; `jmp eval_loop`, reusing the current frame so loops run in constant stack.

; ev_rets -- value-returning handler epilogue: hand off to the frame epilogue.
%macro ev_rets
    jmp eval_return
%endm

; DEF_OP symcell, label -- one branch in the ev_cons operator dispatch.
%macro DEF_OP symcell, label
    beq opp, symcell, label
%endm

; EVAL_UNARY1 evlbl, dolbl -- (op e): evaluate e, call dolbl, return.
%macro EVAL_UNARY1 evlbl, dolbl
evlbl:
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call dolbl
    ev_rets
%endm

; EV_CDR_FORMS evlbl, subr, empty_lbl -- (op e ...): cdr rst -> elst, call subr.
%macro EV_CDR_FORMS evlbl, subr, empty_lbl
evlbl:
    bz rst, empty_lbl
    arg1, rst, zero
    call cdr
    elst, rv, zero
    call subr
    ev_rets
%endm
