; lisp/logic.s -- short-circuit `and` / `or`.
;
; Operands are evaluated left-to-right. All but the last are non-tail; the last
; operand is evaluated as a TAIL call (`jmp eval_loop`), so e.g.
; (or done? (loop (- n 1))) recurses in constant control-stack space. Every exit
; goes through eval_return / eval_loop -- never a bare `rets` -- so the per-frame
; cenv save stays balanced.
;
; `elst` is the full operand list (`rst`); an earlier version used `cdr rst`,
; which silently skipped the first operand.

ev_andf:
    bz rst, ev_and_empty
    elst, rst, zero
ev_and_loop:
    arg1, elst, zero
    call cdr
    bz rv, ev_and_last             ; current operand is the last -> tail
    push dstk, rv
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, elst
    bz rv, ev_and_fail             ; nil -> short-circuit to false
    jmp ev_and_loop
ev_and_last:
    arg1, elst, zero
    call car
    ex, rv, zero
    jmp eval_loop                  ; TAIL
ev_and_empty:
    rv, sym_true, zero             ; (and) => true
    jmp eval_return
ev_and_fail:
    rv, zero, zero
    jmp eval_return

ev_orf:
    bz rst, ev_or_empty
    elst, rst, zero
ev_or_loop:
    arg1, elst, zero
    call cdr
    bz rv, ev_or_last              ; current operand is the last -> tail
    push dstk, rv
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, elst
    bnz rv, ev_or_hit              ; truthy -> short-circuit, return it
    jmp ev_or_loop
ev_or_last:
    arg1, elst, zero
    call car
    ex, rv, zero
    jmp eval_loop                  ; TAIL
ev_or_hit:
    jmp eval_return                ; rv already holds the truthy value
ev_or_empty:
    rv, zero, zero                 ; (or) => nil
    jmp eval_return
