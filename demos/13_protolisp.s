; 13_protolisp.s -- a very small symbolic Lisp interpreter for ULQ.
;
; The proto-Lisp: the purely symbolic predecessor of the typed interpreter in
; the top-level lisp/ directory (which adds fixnums and a copying collector).
;
; A McCarthy-style metacircular evaluator. The ONLY data types are the
; symbol and the cons cell (and nil, the empty list). There are no numbers
; or other types -- everything is symbolic. The REPL reads one top-level
; expression at a time (which may span several input lines -- input is
; refilled on demand until the expression is complete), evaluates it, prints
; the result, and loops. EOF (empty UART read) halts.
;
; Special forms / primitives understood by `eval`:
;   (quote X)            X, unevaluated.  Shorthand:  'X
;   (atom X)             t if X is an atom (symbol or nil), else nil.
;   (eq X Y)             t if X and Y are the same object, else nil.
;   (car X) (cdr X)      list destructuring.
;   (cons X Y)           build a pair.
;   (cond (T1 E1) ...)   evaluate Ei of the first clause whose Ti is non-nil.
;   (lambda (a ...) B)   a function value (self-evaluating).
;   (define NAME E)      bind NAME to the value of E in the global env.
;
; A `;` begins a comment that runs to the end of the input line.
;
; A bare symbol evaluates to its binding if it has one, otherwise to itself
; (so unbound symbols act as self-quoting constants -- handy when all you
; have is symbols). `t` is pre-bound to itself; nil prints as `nil`.
;
; Examples:
;   (car (quote (a b c)))                 -> a
;   (cons (quote x) (quote (y z)))        -> (x y z)
;   (define id (lambda (x) x))            -> id
;   (id (quote hello))                    -> hello
;
; ----------------------------------------------------------------------------
; Object representation (32-bit tagged words):
;   nil      = 0
;   symbol   = address of its interned, null-terminated name in SYMARENA
;              (a small positive value, high bit clear)
;   cons     = (address of its 2-word [car,cdr] cell) | 0x80000000
;              (high bit set -- this is the cons tag, == sign_bias)
; So:  is_cons(x) == (x unsigned >= 0x80000000);  is_nil(x) == (x == 0);
;      otherwise x is a symbol.  Symbols are interned, so `eq` is identity.
;
; Memory map (a 1-megaword address space, 0x00000..0xFFFFF):
;   0x00000..0x0003F  core.s runtime cells
;   0x00040..0x001FF  interpreter data cells + name buffer
;   0x00200..         interpreter code, then library subs
;   0x03000..         SYMLIST  (array of interned symbol addresses)
;   0x04000..         SYMARENA (byte-per-word storage for symbol names)
;   0x40000..0x5FFFF  dstk (data stack, 128 KW, grows down from 0x5FFFF)
;   0x60000..0x7FFFF  rstk (return stack, 128 KW, grows down from 0x7FFFF)
;   0x80000..0xFFFFF  cons heap: half a megaword (0x80000 words = 262144 cells,
;                     two words each), occupying the top half of memory. There
;                     is no garbage collector, so it simply grows upward; since
;                     it sits above everything else, growth is always safe.
;
; The data/return stacks are configured large (128 KW each) so the deeply
; recursive evaluator has ample room. Simulator memory is sparse, so unused
; regions cost nothing.

; All regions are RAM-relative (RAM_BASE = 0x40000000). Spelled as literals
; because %define substitution does not re-expand a define's body.
%define DSTACK_TOP 0x4005FFFF        ; dstk top (0x40000..0x5FFFF, grows down)
%define RSTACK_TOP 0x4007FFFF        ; rstk top (0x60000..0x7FFFF, grows down)

%include "../lib/core.s"
%include "../lib/stack.s"

%define SYMLIST  0x40003000          ; interned-symbol address array
%define SYMARENA 0x40004000          ; symbol name storage
%define CONSHEAP 0x40080000          ; cons heap (grows up to RAM ceiling)

; --- interpreter data ------------------------------------------------------

.org RAM_BASE + 0x40

; runtime state (mutated as the program runs)
sym_free:     .word SYMARENA      ; next free byte address in SYMARENA
sym_count:    .word 0             ; number of interned symbols
cons_free:    .word CONSHEAP      ; next free cell address in cons heap
genv:         .word 0             ; global environment (assoc list object)
cenv:         .word 0             ; current environment for eval
symlist_base: .word SYMLIST
namebuf_base: .word namebuf

; interned special-form / constant symbols (filled by init_syms)
sym_quote:    .word 0
sym_atom:     .word 0
sym_eq:       .word 0
sym_car:      .word 0
sym_cdr:      .word 0
sym_cons:     .word 0
sym_cond:     .word 0
sym_lambda:   .word 0
sym_define:   .word 0
sym_t:        .word 0
sym_nil:      .word 0

; generic argument / return cells
arg1:  .word 0
arg2:  .word 0
rv:    .word 0
found: .word 0

; eval locals
ex:    .word 0
opp:   .word 0
rst:   .word 0

; evlis / apply / cond / pairlis / assoc locals
elst:   .word 0
fn:     .word 0
argl:   .word 0
apold:  .word 0
ccls:   .word 0
cclz:   .word 0
pks:    .word 0
pvs:    .word 0
pbase:  .word 0
pv1:    .word 0
pk2:    .word 0
pv2:    .word 0
ask:    .word 0
asl:    .word 0
aspair: .word 0

; reader locals
rc:      .word 0
ni:      .word 0
nptr:    .word 0
nameptr: .word 0
srcend:  .word 0            ; set once UART input is fully exhausted
deof:    .word 0            ; set by nextns when no more significant input

; printer locals
pox:    .word 0
pocur:  .word 0
pod:    .word 0

; primitive / intern / streq locals
car_addr: .word 0
cdr_addr: .word 0
consp:    .word 0
iidx:     .word 0
slptr:    .word 0
iref:     .word 0
sea:      .word 0
seb:      .word 0
srcp:     .word 0
ich:      .word 0
dstp:     .word 0
pa:       .word 0
pb:       .word 0
ca:       .word 0
cb:       .word 0

namebuf: .fill 40, 0

; --- code ------------------------------------------------------------------

.org RAM_BASE + 0x200

main:
    call init_syms
repl_loop:
    call nextns                    ; skip whitespace/blank lines, refilling input
    bnz deof, repl_quit            ; no more input
    cenv, genv, zero
    call read_expr
    ex, rv, zero
    call eval
    pox, rv, zero
    call print_obj
    set pchr, [10]
    call putc
    jmp repl_loop
repl_quit:
    halt

; ===========================================================================
; Symbol interning
; ===========================================================================

; init_syms: intern the special-form symbols and seed the global env with
; (t . t) so that `t` self-evaluates.
init_syms:
    enter
    set nameptr, [s_quote]  ; call intern ; sym_quote, rv, zero
    call intern
    sym_quote, rv, zero
    set nameptr, [s_atom]
    call intern
    sym_atom, rv, zero
    set nameptr, [s_eq]
    call intern
    sym_eq, rv, zero
    set nameptr, [s_car]
    call intern
    sym_car, rv, zero
    set nameptr, [s_cdr]
    call intern
    sym_cdr, rv, zero
    set nameptr, [s_cons]
    call intern
    sym_cons, rv, zero
    set nameptr, [s_cond]
    call intern
    sym_cond, rv, zero
    set nameptr, [s_lambda]
    call intern
    sym_lambda, rv, zero
    set nameptr, [s_define]
    call intern
    sym_define, rv, zero
    set nameptr, [s_t]
    call intern
    sym_t, rv, zero
    set nameptr, [s_nil]
    call intern
    sym_nil, rv, zero
    ; genv = ( (t . t) )
    arg1, sym_t, zero
    arg2, sym_t, zero
    call cons                      ; rv = (t . t)
    arg1, rv, zero
    arg2, zero, zero
    call cons                      ; rv = ((t . t))
    genv, rv, zero
    rets

; intern: look up the null-terminated string at mem[nameptr] in the symbol
; table; return its address in `rv`, creating a new symbol if needed.
intern:
    enter
    iidx, zero, zero
in_loop:
    bge iidx, sym_count, in_new
    add slptr, symlist_base, iidx
    ld iref, slptr
    sea, iref, zero
    seb, nameptr, zero
    call streq
    bnz rv, in_found
    inc iidx
    jmp in_loop
in_found:
    rv, iref, zero
    rets
in_new:
    iref, sym_free, zero           ; the new symbol's address
    srcp, nameptr, zero
in_copy:
    ld ich, srcp
    dstp, sym_free, zero
    st dstp, ich
    inc sym_free
    inc srcp
    bnz ich, in_copy               ; stop after storing the null terminator
    add slptr, symlist_base, sym_count
    st slptr, iref
    inc sym_count
    rv, iref, zero
    rets

; streq: rv = 1 if the null-terminated strings at mem[sea] and mem[seb] are
; equal, else 0. Leaf.
streq:
    pa, sea, zero
    pb, seb, zero
se_loop:
    ld ca, pa
    ld cb, pb
    bne ca, cb, se_ne
    bz ca, se_eq                   ; equal so far and both at terminator
    inc pa
    inc pb
    jmp se_loop
se_ne:
    rv, zero, zero
    retl
se_eq:
    rv, one, zero
    retl

; ===========================================================================
; Cons-cell primitives (leaf)
; ===========================================================================

; cons: rv = new pair with car=arg1, cdr=arg2.
cons:
    consp, cons_free, zero
    st consp, arg1
    inc consp
    st consp, arg2
    add rv, cons_free, sign_bias   ; tag (high bit set)
    inc cons_free
    inc cons_free
    retl

; car: rv = car(arg1), or nil if arg1 is not a cons.
car:
    bge arg1, sign_bias, car_do
    rv, zero, zero
    retl
car_do:
    sub car_addr, arg1, sign_bias
    ld rv, car_addr
    retl

; cdr: rv = cdr(arg1), or nil if arg1 is not a cons.
cdr:
    bge arg1, sign_bias, cdr_do
    rv, zero, zero
    retl
cdr_do:
    sub cdr_addr, arg1, sign_bias
    inc cdr_addr
    ld rv, cdr_addr
    retl

; cadr / caddr helpers.
cadr:
    enter
    call cdr
    arg1, rv, zero
    call car
    rets
caddr:
    enter
    call cdr
    arg1, rv, zero
    call cdr
    arg1, rv, zero
    call car
    rets

; do_eq: rv = t if arg1 == arg2 (identity), else nil.
do_eq:
    beq arg1, arg2, eq_yes
    rv, zero, zero
    retl
eq_yes:
    rv, sym_t, zero
    retl

; do_atom: rv = t if arg1 is an atom (not a cons), else nil.
do_atom:
    bge arg1, sign_bias, at_no
    rv, sym_t, zero
    retl
at_no:
    rv, zero, zero
    retl

; ===========================================================================
; The evaluator
; ===========================================================================

; eval: evaluate expression `ex` in environment `cenv`; result in `rv`.
eval:
    enter
    bz ex, ev_nil
    bge ex, sign_bias, ev_cons
    ; symbol: assoc(ex, cenv); self-evaluate if unbound
    ask, ex, zero
    asl, cenv, zero
    call assoc
    bnz found, ev_done
    rv, ex, zero
ev_done:
    rets
ev_nil:
    rv, zero, zero
    rets

ev_cons:
    arg1, ex, zero
    call car
    opp, rv, zero
    arg1, ex, zero
    call cdr
    rst, rv, zero
    beq opp, sym_quote,  ev_quote
    beq opp, sym_atom,   ev_atom
    beq opp, sym_eq,     ev_eq
    beq opp, sym_car,    ev_car
    beq opp, sym_cdr,    ev_cdr
    beq opp, sym_cons,   ev_consf
    beq opp, sym_cond,   ev_condf
    beq opp, sym_define, ev_define
    beq opp, sym_lambda, ev_lambda
    jmp ev_apply

ev_quote:                          ; (quote X) -> X
    arg1, rst, zero
    call car
    rets

ev_lambda:                         ; (lambda ...) self-evaluates
    rv, ex, zero
    rets

ev_atom:                           ; (atom X) -> atom?(eval X)
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call do_atom
    rets

ev_car:                            ; (car X) -> car(eval X)
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call car
    rets

ev_cdr:                            ; (cdr X) -> cdr(eval X)
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    arg1, rv, zero
    call cdr
    rets

ev_eq:                             ; (eq A B) -> eq?(eval A, eval B)
    arg1, rst, zero
    call cadr
    push dstk, rv                  ; save B expr
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval                      ; rv = val A
    pop dstk, ex                   ; ex = B expr
    push dstk, rv                  ; save val A
    call eval                      ; rv = val B
    pop dstk, arg1                 ; arg1 = val A
    arg2, rv, zero                 ; arg2 = val B
    call do_eq
    rets

ev_consf:                          ; (cons A B) -> cons(eval A, eval B)
    arg1, rst, zero
    call cadr
    push dstk, rv
    arg1, rst, zero
    call car
    ex, rv, zero
    call eval
    pop dstk, ex
    push dstk, rv
    call eval
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets

ev_condf:                          ; (cond clauses...)
    ccls, rst, zero
    call evcond
    rets

ev_define:                         ; (define NAME E)
    arg1, rst, zero
    call car
    push dstk, rv                  ; save NAME
    arg1, rst, zero
    call cadr
    ex, rv, zero
    call eval                      ; rv = value of E
    pop dstk, arg1                 ; arg1 = NAME
    push dstk, arg1                ; keep NAME to return
    arg2, rv, zero
    call cons                      ; rv = (NAME . value)
    arg1, rv, zero
    arg2, genv, zero
    call cons                      ; rv = new genv
    genv, rv, zero
    pop dstk, rv                   ; return value = NAME
    rets

ev_apply:                          ; (f args...) -- function application
    push dstk, rst                 ; save arg expressions
    ex, opp, zero
    call eval                      ; rv = function value
    pop dstk, rst
    push dstk, rv                  ; save function
    elst, rst, zero
    call evlis                     ; rv = evaluated argument list
    argl, rv, zero
    pop dstk, fn
    call apply
    rets

; evlis: evaluate each element of the list `elst` in `cenv`; rv = result list.
evlis:
    enter
    bz elst, el_nil
    arg1, elst, zero
    call cdr
    push dstk, rv                  ; save tail
    arg1, elst, zero
    call car
    ex, rv, zero
    call eval                      ; rv = evaluated head
    pop dstk, elst                 ; elst = tail
    push dstk, rv                  ; save evaluated head
    call evlis                     ; rv = evaluated tail
    pop dstk, arg1                 ; arg1 = evaluated head
    arg2, rv, zero
    call cons
    rets
el_nil:
    rv, zero, zero
    rets

; evcond: walk the clause list `ccls`; evaluate the consequent of the first
; clause whose test is non-nil. rv = nil if no clause matches.
evcond:
    enter
ec_loop:
    bz ccls, ec_nil
    arg1, ccls, zero
    call car
    push dstk, rv                  ; save clause
    arg1, rv, zero
    call car
    ex, rv, zero
    push dstk, ccls                ; save clause list cursor
    call eval                      ; rv = test value
    pop dstk, ccls
    bnz rv, ec_hit
    drop dstk                      ; discard clause
    arg1, ccls, zero
    call cdr
    ccls, rv, zero
    jmp ec_loop
ec_hit:
    pop dstk, cclz                 ; cclz = matched clause
    arg1, cclz, zero
    call cadr                      ; consequent expression
    ex, rv, zero
    call eval
    rets
ec_nil:
    rv, zero, zero
    rets

; apply: apply function `fn` to argument list `argl`. The function must be a
; (lambda (params...) body) form. The body is evaluated with params bound to
; args over the global environment.
apply:
    enter
    arg1, fn, zero
    call car
    bne rv, sym_lambda, ap_err
    arg1, fn, zero
    call caddr
    push dstk, rv                  ; save body
    arg1, fn, zero
    call cadr
    pks, rv, zero                  ; params
    pvs, argl, zero                ; args
    pbase, genv, zero
    call pairlis                   ; rv = extended environment
    push dstk, cenv                ; save current env
    cenv, rv, zero
    pop dstk, apold
    pop dstk, ex                   ; ex = body
    push dstk, apold
    call eval                      ; rv = body value
    pop dstk, cenv                 ; restore env
    rets
ap_err:
    set pptr, [str_err_fn]
    call puts
    rv, zero, zero
    rets

; pairlis: rv = ((k1.v1) (k2.v2) ... . pbase) pairing keys `pks` with values
; `pvs`, prepended onto the base environment `pbase`.
pairlis:
    enter
    bz pks, pl_base
    arg1, pks, zero
    call car
    push dstk, rv                  ; save key
    arg1, pvs, zero
    call car
    pv1, rv, zero                  ; value
    pop dstk, arg1                 ; arg1 = key
    arg2, pv1, zero
    call cons                      ; rv = (k . v)
    push dstk, rv                  ; save pair
    arg1, pks, zero
    call cdr
    pk2, rv, zero
    arg1, pvs, zero
    call cdr
    pv2, rv, zero
    pks, pk2, zero
    pvs, pv2, zero
    call pairlis                   ; rv = rest of environment
    pop dstk, arg1                 ; arg1 = pair
    arg2, rv, zero
    call cons
    rets
pl_base:
    rv, pbase, zero
    rets

; assoc: search the assoc list `asl` for a pair whose car is `ask`. On a hit,
; rv = the matching value and found = 1; otherwise rv = nil and found = 0.
assoc:
    enter
as_loop:
    bz asl, as_nf
    arg1, asl, zero
    call car
    aspair, rv, zero
    arg1, aspair, zero
    call car
    beq rv, ask, as_hit
    arg1, asl, zero
    call cdr
    asl, rv, zero
    jmp as_loop
as_hit:
    arg1, aspair, zero
    call cdr
    found, one, zero
    rets
as_nf:
    found, zero, zero
    rv, zero, zero
    rets

; ===========================================================================
; The reader (recursive descent; refills input lines on demand)
; ===========================================================================

; nextns: skip spaces and line boundaries -- refilling the input line via
; readline whenever the current line is exhausted -- and stop at the next
; significant character. On return rc = that character (NOT consumed) and
; deof = 0; or, when all input is exhausted, rc = 0 and deof = 1. This is what
; lets a single top-level expression span multiple input lines.
nextns:
    enter
nn_loop:
    peek_ch rc
    bz rc, nn_fill                 ; null terminator: current line exhausted
    beq rc, [32], nn_adv           ; space: skip
    beq rc, [59], nn_skipeol       ; ';' begins a comment: skip to end of line
    deof, zero, zero
    rets
nn_adv:
    inc linepos
    jmp nn_loop
nn_skipeol:
    peek_ch rc
    bz rc, nn_fill
    inc linepos
    jmp nn_skipeol
nn_fill:
    bnz srcend, nn_eof
    call readline
    bnz lineof, nn_seteof
    linepos, zero, zero
    jmp nn_loop
nn_seteof:
    srcend, one, zero
nn_eof:
    rc, zero, zero
    deof, one, zero
    rets

; read_expr: parse one s-expression; rv = object. Assumes the next significant
; char is already available (callers reach a significant char via nextns).
read_expr:
    enter
    call nextns
    bnz deof, re_eofret
    beq rc, [40], re_list          ; '('
    beq rc, [41], re_rparen        ; ')'
    beq rc, [39], re_quote         ; '\''
    call read_atom
    rets
re_list:
    inc linepos                    ; consume '('
    call read_list
    rets
re_quote:
    inc linepos                    ; consume '\''
    call read_expr
    arg1, rv, zero
    arg2, zero, zero
    call cons                      ; (E)
    arg1, sym_quote, zero
    arg2, rv, zero
    call cons                      ; (quote E)
    rets
re_rparen:
    inc linepos
    rv, zero, zero
    rets
re_eofret:
    rv, zero, zero
    rets

; read_list: parse list elements until ')' or end of input. rv = list object.
read_list:
    enter
    call nextns
    bnz deof, rl_endret            ; input ended mid-list: close it forgivingly
    beq rc, [41], rl_close
    call read_expr
    push dstk, rv                  ; save element
    call read_list                 ; rv = rest of list
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets
rl_close:
    inc linepos                    ; consume ')'
    rv, zero, zero
    rets
rl_endret:
    rv, zero, zero
    rets

; read_atom: collect a symbol name into namebuf, intern it; rv = symbol (or
; nil if the name is "nil").
read_atom:
    enter
    ni, zero, zero
ra_loop:
    peek_ch rc
    bz rc, ra_term
    beq rc, [32], ra_term          ; space
    beq rc, [40], ra_term          ; '('
    beq rc, [41], ra_term          ; ')'
    beq rc, [39], ra_term          ; '\''
    beq rc, [59], ra_term          ; ';' (comment)
    add nptr, namebuf_base, ni
    st nptr, rc
    inc ni
    inc linepos
    jmp ra_loop
ra_term:
    add nptr, namebuf_base, ni
    st nptr, zero                  ; null-terminate
    nameptr, namebuf_base, zero
    call intern
    beq rv, sym_nil, ra_isnil
    rets
ra_isnil:
    rv, zero, zero
    rets

; ===========================================================================
; The printer
; ===========================================================================

; print_obj: write a readable representation of object `pox` to the UART.
print_obj:
    enter
    bz pox, po_nil
    bge pox, sign_bias, po_cons
    pptr, pox, zero                ; symbol: name address is the symbol
    call puts
    rets
po_nil:
    set pptr, [s_nil]
    call puts
    rets
po_cons:
    set pchr, [40]                 ; '('
    call putc
    pocur, pox, zero
po_loop:
    arg1, pocur, zero
    call car
    push dstk, pocur
    pox, rv, zero
    call print_obj
    pop dstk, pocur
    arg1, pocur, zero
    call cdr
    pod, rv, zero
    bz pod, po_close
    bge pod, sign_bias, po_more
    set pchr, [32]                 ; improper list: " . "
    call putc
    set pchr, [46]
    call putc
    set pchr, [32]
    call putc
    pox, pod, zero
    call print_obj
    jmp po_close
po_more:
    set pchr, [32]                 ; ' '
    call putc
    pocur, pod, zero
    jmp po_loop
po_close:
    set pchr, [41]                 ; ')'
    call putc
    rets

; --- string constants ------------------------------------------------------

s_quote:    .strz "quote"
s_atom:     .strz "atom"
s_eq:       .strz "eq"
s_car:      .strz "car"
s_cdr:      .strz "cdr"
s_cons:     .strz "cons"
s_cond:     .strz "cond"
s_lambda:   .strz "lambda"
s_define:   .strz "define"
s_t:        .strz "t"
s_nil:      .strz "nil"
str_err_fn: .strz "ERR: not a function\n"

%include "../lib/subs.s"
