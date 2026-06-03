; lisp/define.s -- define, lambda, closure construction.

; closure_build: pbase=env, pks=params, ex=body expr; rv = (lambda env params body).
closure_build:
    enter
    push dstk, pks
    arg2, zero, zero
    arg1, ex, zero
    call cons                       ; (body)
    pop dstk, arg1                  ; params
    arg2, rv, zero
    call cons                       ; (params body)
    arg1, pbase, zero
    arg2, rv, zero
    call cons                       ; (env params body)
    arg1, sym_lambda, zero
    arg2, rv, zero
    call cons
    rets

; ev_make_body: elst = (e ...) -> rv = single expr or (begin e ...)
ev_make_body:
    enter
    arg1, elst, zero
    call car
    push dstk, rv
    arg1, elst, zero
    call cdr
    bz rv, emb_one
    pop dstk, arg1
    arg2, elst, zero
    arg1, sym_begin, zero
    call cons
    rets
emb_one:
    pop dstk, rv
    rets

; ev_lambda: (lambda params . body) in ex; captures cenv.
ev_lambda:
    apold, cenv, zero
    arg1, ex, zero
    call cadr
    pks, rv, zero
    arg1, ex, zero
    call cddr
    elst, rv, zero
    call ev_make_body
    ex, rv, zero
    pbase, apold, zero
    call closure_build
    ev_rets

; (define name value-expr).  Top-level bindings land in genv; a define inside a
; body is spliced into the current lexical environment (see ev_def_prebind).
; We PREBIND the name (to nil) BEFORE evaluating the value, so a self-referential
; value -- e.g. a local recursive lambda -- can resolve its own name: internal
; define then behaves like a one-binding letrec*. set_binding writes the computed
; value into that pre-made pair.
ev_define:
    arg1, rst, zero
    call car
    bcons rv, ev_def_fn            ; (define (f ...) body ...) -> function form
    ask, rv, zero                  ; name symbol
    call ev_def_prebind
    arg1, rst, zero
    call cadr
    ex, rv, zero
    push dstk, ask                 ; preserve the name: eval_loop overwrites `ask`
    call eval                      ; on every symbol lookup in the value expr
    pop dstk, ask                  ; restore the name before binding it
    push dstk, rv
    call set_binding
    rv, ask, zero
    ev_rets

; ev_def_prebind: ask = name; ensure a (name . nil) binding exists where the rest
; of the current body will see it.
;   * top level (cenv == genv): prepend a fresh (name . nil) onto genv.
;   * internal: SPLICE (name . nil) into cenv IN PLACE -- mutate the head pair's
;     cdr instead of rebinding the cenv register. `eval` callee-saves cenv, so a
;     register rebind here would be undone the instant this define's own eval
;     frame returns (the historical "internal define doesn't persist" bug);
;     mutating the structure cenv already points at is what carries the binding
;     forward to the later forms of the body.
ev_def_prebind:
    enter
    arg1, ask, zero
    arg2, zero, zero
    call cons                      ; rv = (name . nil)
    beq cenv, genv, ev_dpb_g
    push dstk, rv                  ; spill the new binding across the splice cons
    arg1, cenv, zero
    call cdr                       ; tail = cdr(cenv)
    pop dstk, arg1                 ; arg1 = (name . nil)
    arg2, rv, zero                 ; arg2 = tail
    call cons                      ; rv = ((name . nil) . tail)
    arg1, cenv, zero
    arg2, rv, zero
    call set_cdr                   ; cenv := (head (name . nil) . tail)
    rets
ev_dpb_g:
    arg1, rv, zero
    arg2, genv, zero
    call cons
    genv, rv, zero
    cenv, rv, zero
    rets

ev_def_fn:
    arg1, rst, zero
    call car
    push dstk, rv
    arg1, rv, zero
    call car
    ask, rv, zero
    call ev_def_prebind
    pop dstk, arg1
    call cdr
    pks, rv, zero
    arg1, rst, zero
    call cdr
    elst, rv, zero
    call ev_make_body
    ex, rv, zero
    pbase, cenv, zero
    call closure_build
    push dstk, rv                   ; spill the closure across set_binding's GC
    call set_binding                ; consumes the spilled value (pops dstk -> arg2)
    rv, ask, zero
    ev_rets
