; lisp/bind.s -- let / let* / letrec / set! / guard / list.

; let / let* / letrec all extend the environment, then evaluate the body in
; TAIL position (jmp eval_body). They do NOT restore cenv themselves: the new
; environment simply becomes the frame's environment, and eval's per-frame
; callee-save restores the caller's cenv when the frame finally yields.

; (let ((v init) ...) body ...)            plain let
; (let name ((v init) ...) body ...)       named let -- a local recursive loop
; The head after `let` distinguishes them: a binding list (cons or ()) is plain;
; a symbol is the loop name.
ev_letf:
    arg1, rst, zero
    call car
    bz rv, ev_let_plain            ; () bindings
    bcons rv, ev_let_plain         ; (binding ...) bindings
    jmp ev_named_let               ; symbol head -> named let
ev_let_plain:
    arg1, rst, zero
    call cdr
    push dstk, rv                  ; body forms (saved -- ev_bind_inits clobbers rst)
    arg1, rst, zero
    call car
    elst, rv, zero
    call ev_bind_inits             ; rv = new env over cenv (inits eval'd in cenv)
    cenv, rv, zero
    pop dstk, elst
    jmp eval_body                  ; TAIL

; named let: (let loop ((v init) ...) body ...) behaves as
;   ((letrec ((loop (lambda (v ...) body ...))) loop) init ...)
; We build the loop closure in a placeholder env that binds `loop` to it, then
; apply it to the evaluated inits in TAIL position -- so the loop iterates in
; constant stack like any other tail call.
; The closure is built BEFORE the inits are evaluated, because evaluating an
; init clobbers `ex` (and rst) -- and the closure body lives in `ex`.
ev_named_let:
    arg1, rst, zero
    call car
    ask, rv, zero                  ; loop name
    arg1, rst, zero
    call cadr
    push dstk, rv                  ; bindings  [.., binds]
    elst, rv, zero
    call nl_vars                   ; params = (v ...)
    pks, rv, zero
    arg1, rst, zero
    call cddr
    elst, rv, zero
    call ev_make_body              ; body expr (begin ...) in ex
    ex, rv, zero
    arg1, ask, zero
    arg2, zero, zero
    call cons                      ; (loop . nil) placeholder binding
    push dstk, rv                  ; [.., binds, pair]
    arg1, rv, zero
    arg2, cenv, zero
    call cons                      ; E1 = (pair . cenv)
    pbase, rv, zero
    call closure_build             ; rv = (lambda E1 params body)
    fn, rv, zero
    peek dstk, arg1                ; placeholder pair
    arg2, fn, zero
    call set_cdr                   ; pair := (loop . closure) -> loop sees itself
    drop dstk                      ; drop pair
    pop dstk, elst                 ; bindings
    push dstk, fn                  ; spill the loop closure across the init evals:
    call nl_inits                  ; a user-call init runs the evaluator, which
    pop dstk, fn                   ; clobbers fn (and could otherwise collect it)
    argl, rv, zero
    jmp tail_apply                 ; TAIL

; nl_vars: elst = ((v init) ...) -> rv = (v ...)
nl_vars:
    enter
    bz elst, nlv_nil
    arg1, elst, zero
    call car
    arg1, rv, zero
    call car                       ; v
    push dstk, rv
    arg1, elst, zero
    call cdr
    elst, rv, zero
    call nl_vars
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets
nlv_nil:
    rv, zero, zero
    rets

; nl_inits: elst = ((v init) ...) -> rv = (eval init ...) in the current cenv.
nl_inits:
    enter
    bz elst, nli_nil
    arg1, elst, zero
    call car
    arg1, rv, zero
    call cadr                      ; init expr
    ex, rv, zero
    push dstk, elst                ; preserve the cursor: a user-call init reuses
    call eval                      ; elst as evaluator scratch
    pop dstk, elst
    push dstk, rv
    arg1, elst, zero
    call cdr
    elst, rv, zero
    call nl_inits
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets
nli_nil:
    rv, zero, zero
    rets

ev_letstarf:
    arg1, rst, zero
    call cdr
    push dstk, rv                  ; body forms
    arg1, rst, zero
    call car
    elst, rv, zero
    call ev_letstar_bind           ; extends cenv sequentially
    pop dstk, elst
    jmp eval_body                  ; TAIL

ev_letrecf:
    arg1, rst, zero
    call cdr
    push dstk, rv                  ; body forms
    arg1, rst, zero
    call car
    elst, rv, zero
    call ev_letrec_setup           ; nil placeholders in extended cenv
    arg1, rst, zero
    call car
    elst, rv, zero
    call ev_letrec_inits           ; eval inits, set! into the placeholders
    pop dstk, elst
    jmp eval_body                  ; TAIL

ev_setbangf:
    arg1, rst, zero
    call car
    push dstk, rv
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval
    push dstk, rv
    pop dstk, arg2
    pop dstk, ask
    push dstk, arg2
    call set_binding_lookup
    rv, arg2, zero
    ev_rets

ev_listf:
    elst, rst, zero
    call evlis
    ev_rets
