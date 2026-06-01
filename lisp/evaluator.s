; lisp/evaluator.s -- evaluator (assemble via lisp.s only).
;
; Module map (in include order):
;   macros.s    ev_rets, DEF_OP, EVAL_UNARY1, EV_CDR_FORMS
;   env.s       assoc, pairlis, let binding helpers
;   num.s       eval2, untag2, fixnum ops
;   primops.s   unary/binary primitives (evaluate-then-call)
;   seq.s       quote, if, begin
;   cond.s      cond, case, evcond
;   logic.s     and, or
;   bind.s      let*, set!, list, guard
;   define.s    define, lambda, closures
;   apply.s     apply
;   io.s        putc, getc, write, eval
;   engine.s    eval, ev_cons (+ dispatch.s), evlis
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
%include "engine.s"
