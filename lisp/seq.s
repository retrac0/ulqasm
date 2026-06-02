; lisp/seq.s -- quote, if, begin, and the shared tail-body sequencer.

ev_quote:
    arg1, rst, zero
    call car
    ev_rets

; (if test consequent [alternative]) -- the test is non-tail; the chosen branch
; is evaluated in TAIL position.
ev_if:
    push dstk, rst
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, rst
    bz rv, ev_if_alt
    arg1, rst, zero
    call cadr
    ex, rv, zero
    jmp eval_loop                  ; TAIL: consequent
ev_if_alt:
    arg1, rst, zero
    call caddr                     ; nil when there is no alternative
    ex, rv, zero
    jmp eval_loop                  ; TAIL

ev_beginf:
    arg1, ex, zero
    call cdr
    elst, rv, zero
    jmp eval_body                  ; TAIL

; (when test body ...) -- body is a TAIL position when test is truthy.
ev_whenf:
    push dstk, rst
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, rst
    bz rv, ev_when_skip
    arg1, rst, zero
    call cdr
    elst, rv, zero
    jmp eval_body                  ; TAIL
ev_when_skip:
    rv, zero, zero
    jmp eval_return

; (unless test body ...) -- body is a TAIL position when test is falsy.
ev_unlessf:
    push dstk, rst
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, rst
    bnz rv, ev_unless_skip
    arg1, rst, zero
    call cdr
    elst, rv, zero
    jmp eval_body                  ; TAIL
ev_unless_skip:
    rv, zero, zero
    jmp eval_return

; eval_body: evaluate the body forms in `elst` in the current `cenv`. All forms
; but the last are evaluated for effect (non-tail `call eval`); the LAST form is
; evaluated in tail position by re-entering the loop. Reached via `jmp eval_body`
; (with `elst` set) -- it is a tail-merged continuation, not a callable
; subroutine, so it never returns normally. Used by begin, let / let* / letrec,
; when / unless, and matched cond / case clause bodies.
eval_body:
    bz elst, ebd_empty
ebd_loop:
    arg1, elst, zero
    call cdr
    bz rv, ebd_last
    push dstk, rv                  ; save the remaining body
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, elst
    jmp ebd_loop
ebd_last:
    arg1, elst, zero
    call car
    ex, rv, zero
    jmp eval_loop                  ; TAIL
ebd_empty:
    rv, zero, zero
    jmp eval_return

; evbegin: like eval_body but a RETURNING subroutine (value of the last form in
; `rv`). Used by the dynamic-extent forms (fluid-let / guard), whose bodies are
; intentionally non-tail so cleanup can run afterward -- see Architecture.md.
evbegin:
    enter
eb_loop:
    bz elst, eb_nil
    push dstk, elst
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval
    set evbeg_rv, rv
    pop dstk, elst
    arg1, elst, zero
    call cdr
    elst, rv, zero
    jmp eb_loop
eb_nil:
    set rv, evbeg_rv
    rets
