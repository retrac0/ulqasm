; lisp/macros.s -- shared evaluator macros (include after types.s).
; Requires ev_rets; the including module must define eval and ev_cons.

%macro ev_rets
    %gensym done
    bz estk_sp, done
    dec estk_sp
done:
    rets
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
