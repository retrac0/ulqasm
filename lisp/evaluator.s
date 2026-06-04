; lisp/evaluator.s -- evaluator (assemble via lisp.s only).
;
; Module map (in include order):
;   macros.s    ev_rets (-> eval_return), DEF_OP, EVAL_UNARY1
;   env.s       assoc, pairlis, let binding helpers
;   num.s       eval2, untag2, fixnum ops
;   primops.s   unary/binary primitives (evaluate-then-call)
;   seq.s       quote, if, begin, when, unless, eval_body, evbegin
;   cond.s      cond (incl. =>), case, cond_find
;   logic.s     and, or
;   bind.s      let, let*, letrec, named let, set!, list
;   dynamic.s   fluid-let, lookup
;   guard.s     guard, raise
;   contin.s    reset, shift (delimited continuations)
;   define.s    define, lambda, closures
;   apply.s     apply, tail_apply
;   io.s        putc, getc, write, eval
;   engine.s    eval loop, ev_cons (+ dispatch.s), evlis, tail apply path
;
; Adding a builtin: symbols.s + data.s + strings.s, dispatch.s, handler module.

%include "macros.s"
%include "env.s"
%include "num.s"
%include "primops.s"
%include "seq.s"
%include "cond.s"
%include "logic.s"
%include "bind.s"
%include "dynamic.s"
%include "guard.s"
%include "contin.s"
%include "define.s"
%include "apply.s"
%include "io.s"
%include "primio.s"
%include "engine.s"
