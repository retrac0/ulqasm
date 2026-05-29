; 14_lisp_typed.s -- a small Lisp with fixnums and a copying garbage collector.
;
; A full rewrite of 13_lisp.s. It keeps the McCarthy-style metacircular
; evaluator and the recursive-descent reader, but adds two things:
;
;   1. A real *fixnum* type (immediate 30-bit unsigned integers), with the
;      arithmetic / comparison forms  + - * / mod = <  .
;   2. A genuine heap: `cons` allocates from one of two semispaces and, when
;      the active half fills, a stop-and-copy (Cheney) collector reclaims the
;      dead cells. The bump-only "grow forever" heap of 13_lisp is gone.
;
; ----------------------------------------------------------------------------
; The type set (four object kinds, one 32-bit tagged word each):
;
;   nil      = 0                                  test: bz x
;   symbol   = interned name address in SYMARENA  test: x < 0x40000000 (else)
;              (a small positive value; permanent, never moved by the GC)
;   fixnum   = value | 0x40000000 (== fixtag)     test: fixtag <= x < sign_bias
;              (immediate; a 30-bit unsigned payload; no heap storage)
;   cons     = cell_addr | 0x80000000 (sign_bias) test: x >= sign_bias
;              (the 2-word [car,cdr] cell lives in a semispace; the ONLY
;               object kind the collector ever moves)
;
; Booleans are just the symbols t / nil; functions are lambda lists (conses),
; so no extra tags are needed for them. Because equal fixnums are identical
; words, `eq` and `atom` work on fixnums with no special cases. Fixnum
; arithmetic is modulo 2^30 (results are masked to 30 bits); there are no
; negative literals, so `-` is the subtraction operator, not a sign.
;
; ----------------------------------------------------------------------------
; Special forms / primitives understood by `eval`:
;   (quote X)  'X        X, unevaluated
;   (atom X)             t if X is an atom (symbol, fixnum, or nil), else nil
;   (eq X Y)             t if X and Y are the same object, else nil
;   (car X) (cdr X)      list destructuring
;   (cons X Y)           build a pair
;   (cond (T1 E1) ...)   first clause whose test is non-nil
;   (lambda (a ...) B)   a function value (self-evaluating)
;   (define NAME E)      bind NAME globally to the value of E
;   (+ A B) (- A B) (* A B) (/ A B) (mod A B)   fixnum arithmetic
;   (= A B) (< A B)      fixnum comparison -> t / nil
; Bare symbols evaluate to their binding, else to themselves; `t` is pre-bound.
; A `;` starts a comment that runs to the end of the input line.
;
; ----------------------------------------------------------------------------
; Memory map (a 1-megaword address space, 0x00000..0xFFFFF):
;   0x00000..0x0003F  core.s runtime cells
;   0x00040..0x001FF  interpreter cells (incl. the GC root block) + name buffer
;   0x00200..         interpreter code, then library subs
;   0x03000..         SYMLIST  (array of interned symbol addresses)
;   0x04000..         SYMARENA (byte-per-word storage for symbol names)
;   0x40000..0x5FFFF  dstk (data stack, grows down from 0x5FFFF) -- a GC root
;   0x60000..0x7FFFF  rstk (return stack, grows down from 0x7FFFF) -- return
;                     addresses only, so the collector never scans it
;   0x80000..0xBFFFF  semispace 0  (0x40000 words = 131072 two-word cells)
;   0xC0000..0xFFFFF  semispace 1  (likewise)
;
; The collector flips between the two semispaces. At any one time only one is
; live, so the usable heap is 131072 cells, but dead cells are reclaimed, so a
; long-running session that produces garbage never exhausts memory.
;
; ----------------------------------------------------------------------------
; Garbage collection (stop-and-copy, Cheney's iterative algorithm):
;
; `cons` is the sole allocator and the sole place a collection can begin. It is
; only ever reached from contexts where every live object is reachable from the
; ROOT SET, which is exactly:
;   (a) the contiguous block of object-holding cells [roots_lo, roots_end), and
;   (b) the live region of the data stack [dstk+1, DSTACK_TOP].
; Every value pushed on dstk by this interpreter is a Lisp object, and the
; return stack holds only return addresses, so scanning those two regions finds
; every root.
;
; A collection: flip from/to space; forward every root cell in place; then
; Cheney-scan the freshly copied cells in to-space, forwarding each car and cdr,
; until the scan pointer catches the allocation pointer. `forward` copies a cons
; the first time it is seen (leaving a forwarding pointer -- a "broken heart" --
; in the old car slot) and returns the existing copy on later visits; immediates
; (nil / symbol / fixnum) pass through untouched.

%include "../lib/core.s"
%include "../lib/stack.s"

; Enlarge the data/return stacks well past lib/stack.s's 4 KW defaults: the
; metacircular evaluator recurses deeply, and a too-small return stack will
; silently grow into the data stack and corrupt it.
;
; These overrides are intentionally placed AFTER the include. lib/stack.s
; guards its defaults with `%ifndef DSTACK_TOP`, but the assembler collects
; every %define in the unit before it evaluates any conditional, so the library
; default (appearing first, inside the include) would otherwise win on the
; last-write rule. Defining the larger values here, after the include, makes
; them take effect.
%define DSTACK_TOP 0x5FFFF
%define RSTACK_TOP 0x7FFFF

%define SYMLIST    0x3000
%define SYMARENA   0x4000
%define SEMISPACE0 0x80000
%define SEMISPACE1 0xC0000
%define SEMISIZE   0x40000

; --- interpreter data ------------------------------------------------------

.org 0x40

; runtime state / GC bookkeeping (raw values -- NOT scanned as roots)
sym_free:     .word SYMARENA      ; next free byte address in SYMARENA
sym_count:    .word 0             ; number of interned symbols
symlist_base: .word SYMLIST
namebuf_base: .word namebuf

fromspace:    .word SEMISPACE0    ; base of the currently-live semispace
tospace:      .word SEMISPACE1    ; base of the reserve semispace
cons_free:    .word SEMISPACE0    ; bump pointer into the live semispace
heap_end:     .word 0             ; fromspace + SEMISIZE (set by init)
tofence:      .word 0             ; tospace + SEMISIZE (set during a collection)
gc_scan:      .word 0             ; Cheney scan cursor
semisize:     .word SEMISIZE
dstk_top:     .word DSTACK_TOP
fixtag:       .word 0x40000000    ; fixnum tag bit
mask30:       .word 0x3FFFFFFF    ; low 30 bits (fixnum payload mask)
roots_lo_c:   .word roots_lo      ; address of first root cell
roots_end_c:  .word roots_end     ; address just past the last root cell

; interned special-form / operator / constant symbols (filled by init_syms).
; These hold symbols (immediates), so the collector need not scan them.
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
sym_add:      .word 0
sym_sub:      .word 0
sym_mul:      .word 0
sym_div:      .word 0
sym_mod:      .word 0
sym_numeq:    .word 0
sym_lt:       .word 0

; --- GC root block: object-holding cells, scanned in place by the collector.
; Every cell here always holds nil or a valid tagged object, never raw scratch.
roots_lo:
genv:   .word 0                   ; global environment (assoc list)
cenv:   .word 0                   ; current environment for eval
arg1:   .word 0                   ; generic argument / cons inputs
arg2:   .word 0
rv:     .word 0                   ; generic return value
opp:    .word 0                   ; eval: operator
rst:    .word 0                   ; eval: argument expressions
elst:   .word 0                   ; evlis: list cursor
fn:     .word 0                   ; apply: function
argl:   .word 0                   ; apply: evaluated arguments
apold:  .word 0                   ; apply: saved environment
ccls:   .word 0                   ; cond: clause cursor
cclz:   .word 0                   ; cond: matched clause
pks:    .word 0                   ; pairlis: keys
pvs:    .word 0                   ; pairlis: values
pbase:  .word 0                   ; pairlis: base environment
pv1:    .word 0                   ; pairlis: a value
pk2:    .word 0                   ; pairlis: rest of keys
pv2:    .word 0                   ; pairlis: rest of values
ask:    .word 0                   ; assoc: key
asl:    .word 0                   ; assoc: list cursor
aspair: .word 0                   ; assoc: matched pair
roots_end:

; --- non-root locals (raw values: counters, addresses, chars, flags) -------
found:  .word 0                   ; assoc: hit flag

; eval numeric scratch
na:     .word 0
nb:     .word 0
nr:     .word 0
numok:  .word 0

; eval locals
ex:     .word 0                   ; expression under evaluation (consumed
                                  ; immediately, never live across a cons)

; reader locals
rc:      .word 0
ni:      .word 0
nptr:    .word 0
nameptr: .word 0
srcend:  .word 0
deof:    .word 0
nck:     .word 0                  ; number scan/parse cursor
ncnt:    .word 0
nchr:    .word 0
nacc:    .word 0                  ; number accumulator

; printer locals
pox:    .word 0
pocur:  .word 0
pod:    .word 0
pfv:    .word 0                   ; fixnum value being printed

; intern / streq locals
iidx:     .word 0
slptr:    .word 0
iref:     .word 0
sea:      .word 0
seb:      .word 0
srcp:     .word 0
ich:      .word 0
dstp:     .word 0
car_addr: .word 0
cdr_addr: .word 0
consp:    .word 0
cnw:      .word 0                 ; cons: space-check scratch
pa:       .word 0
pb:       .word 0
ca:       .word 0
cb:       .word 0

; GC scratch (raw)
gp:     .word 0                   ; root/stack/scan pointer
gv:     .word 0                   ; value loaded from a cell
gtmp:   .word 0                   ; flip scratch
fwv:    .word 0                   ; forward: input value
fwr:    .word 0                   ; forward: result value
fwa:    .word 0                   ; forward: old cell address
fwc:    .word 0                   ; forward: old car
fwt:    .word 0                   ; forward: candidate to-space address
fwx:    .word 0                   ; forward: word-address scratch
fwd:    .word 0                   ; forward: old cdr

namebuf: .fill 40, 0

; --- code ------------------------------------------------------------------

.org 0x200

main:
    add heap_end, fromspace, semisize   ; arm the allocator before any cons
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

; init_syms: intern the special-form / operator symbols and seed the global
; env with (t . t) so that `t` self-evaluates.
init_syms:
    enter
    set nameptr, [s_quote]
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
    set nameptr, [s_add]
    call intern
    sym_add, rv, zero
    set nameptr, [s_sub]
    call intern
    sym_sub, rv, zero
    set nameptr, [s_mul]
    call intern
    sym_mul, rv, zero
    set nameptr, [s_div]
    call intern
    sym_div, rv, zero
    set nameptr, [s_mod]
    call intern
    sym_mod, rv, zero
    set nameptr, [s_numeq]
    call intern
    sym_numeq, rv, zero
    set nameptr, [s_lt]
    call intern
    sym_lt, rv, zero
    ; genv = ( (t . t) )
    arg1, sym_t, zero
    arg2, sym_t, zero
    call cons                      ; rv = (t . t)
    arg1, rv, zero
    arg2, zero, zero
    call cons                      ; rv = ((t . t))
    genv, rv, zero
    rets

; intern: look up the null-terminated string at mem[nameptr]; return its
; address in `rv`, creating a new symbol if needed.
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
    iref, sym_free, zero
    srcp, nameptr, zero
in_copy:
    ld ich, srcp
    dstp, sym_free, zero
    st dstp, ich
    inc sym_free
    inc srcp
    bnz ich, in_copy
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
    bz ca, se_eq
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
; Cons-cell primitives and the garbage collector
; ===========================================================================

; cons: rv = new pair with car=arg1, cdr=arg2. Triggers a collection (which may
; move arg1/arg2 -- both are roots, so they are forwarded) if the live
; semispace cannot hold another cell. Non-leaf: it may call gc.
cons:
    enter
    mov cnw, cons_free
    inc cnw
    inc cnw                        ; cnw = cons_free + 2
    ble cnw, heap_end, cons_do
    call gc
    mov cnw, cons_free
    inc cnw
    inc cnw
    ble cnw, heap_end, cons_do
    set pptr, [str_oom]
    call puts
    halt
cons_do:
    mov consp, cons_free
    st consp, arg1
    inc consp
    st consp, arg2
    add rv, cons_free, sign_bias   ; tag (high bit set)
    inc cons_free
    inc cons_free
    rets

; forward: in fwv (a tagged object), out fwr (its location after this GC).
; Immediates are returned unchanged; a cons is copied to to-space the first
; time it is seen and a forwarding pointer is left behind. Leaf.
forward:
    blt fwv, sign_bias, fw_imm     ; nil / symbol / fixnum: not moved
    sub fwa, fwv, sign_bias        ; fwa = car-slot address of the old cell
    ld fwc, fwa                    ; fwc = old car
    blt fwc, sign_bias, fw_copy    ; car not a cons -> cell not yet forwarded
    sub fwt, fwc, sign_bias
    blt fwt, tospace, fw_copy      ; car points outside to-space -> not a marker
    bge fwt, tofence, fw_copy
    fwr, fwc, zero                 ; already forwarded: car IS the new pointer
    retl
fw_copy:
    add fwr, cons_free, sign_bias  ; new tagged pointer
    st cons_free, fwc              ; mem[free]   = old car
    sub fwx, fwa, neg1             ; fwx = old cdr address (fwa + 1)
    ld fwd, fwx
    sub fwx, cons_free, neg1       ; fwx = new cdr address (free + 1)
    st fwx, fwd                    ; mem[free+1] = old cdr
    st fwa, fwr                    ; install forwarding marker in old car slot
    inc cons_free
    inc cons_free
    retl
fw_imm:
    fwr, fwv, zero
    retl

; gc: a full stop-and-copy collection. Non-leaf. On entry the live data is in
; `fromspace`; we copy everything reachable into `tospace`, then swap the two so
; future allocation continues in the space we just filled.
gc:
    enter
    ; aim the allocation / scan pointers at the (empty) to-space
    mov cons_free, tospace
    mov gc_scan, tospace
    add tofence, tospace, semisize
    ; forward the root cells [roots_lo, roots_end)
    mov gp, roots_lo_c
gc_rloop:
    bge gp, roots_end_c, gc_rdone
    ld gv, gp
    mov fwv, gv
    call forward
    st gp, fwr
    inc gp
    jmp gc_rloop
gc_rdone:
    ; forward the live data-stack slots [dstk+1, DSTACK_TOP]
    mov gp, dstk
    inc gp
gc_sloop:
    bgt gp, dstk_top, gc_sdone
    ld gv, gp
    mov fwv, gv
    call forward
    st gp, fwr
    inc gp
    jmp gc_sloop
gc_sdone:
    ; Cheney scan: forward car and cdr of each copied cell
gc_cloop:
    bge gc_scan, cons_free, gc_cdone
    ld gv, gc_scan
    mov fwv, gv
    call forward
    st gc_scan, fwr
    inc gc_scan
    ld gv, gc_scan
    mov fwv, gv
    call forward
    st gc_scan, fwr
    inc gc_scan
    jmp gc_cloop
gc_cdone:
    ; swap roles: the space we just filled becomes the live space
    mov gtmp, fromspace
    mov fromspace, tospace
    mov tospace, gtmp
    mov heap_end, tofence
    rets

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

; do_atom: rv = t if arg1 is an atom (not a cons), else nil. Fixnums, symbols,
; and nil all have the high bit clear, so all count as atoms.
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
    bge ex, fixtag, ev_self        ; fixnum: self-evaluating
    ; symbol: assoc(ex, cenv); self-evaluate if unbound
    ask, ex, zero
    asl, cenv, zero
    call assoc
    bnz found, ev_done
    rv, ex, zero
ev_done:
    rets
ev_self:
    rv, ex, zero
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
    beq opp, sym_add,    ev_add
    beq opp, sym_sub,    ev_sub
    beq opp, sym_mul,    ev_mul
    beq opp, sym_div,    ev_div
    beq opp, sym_mod,    ev_mod
    beq opp, sym_numeq,  ev_numeq
    beq opp, sym_lt,     ev_lt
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
    call eval2
    call do_eq
    rets

ev_consf:                          ; (cons A B) -> cons(eval A, eval B)
    call eval2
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

; --- fixnum arithmetic / comparison ----------------------------------------

ev_add:
    call eval2
    call untag2
    bz numok, ev_numerr
    add nr, na, nb
    and nr, nr, mask30
    add rv, nr, fixtag
    rets
ev_sub:
    call eval2
    call untag2
    bz numok, ev_numerr
    sub nr, na, nb
    and nr, nr, mask30
    add rv, nr, fixtag
    rets
ev_mul:
    call eval2
    call untag2
    bz numok, ev_numerr
    mul nr, na, nb
    and nr, nr, mask30
    add rv, nr, fixtag
    rets
ev_div:
    call eval2
    call untag2
    bz numok, ev_numerr
    bz nb, ev_numerr               ; division by zero
    div nr, na, nb
    and nr, nr, mask30
    add rv, nr, fixtag
    rets
ev_mod:
    call eval2
    call untag2
    bz numok, ev_numerr
    bz nb, ev_numerr
    mod nr, na, nb
    and nr, nr, mask30
    add rv, nr, fixtag
    rets
ev_numeq:                          ; (= A B)
    call eval2
    call untag2
    bz numok, ev_numerr
    beq na, nb, ev_num_t
    rv, zero, zero
    rets
ev_lt:                             ; (< A B)
    call eval2
    call untag2
    bz numok, ev_numerr
    blt na, nb, ev_num_t
    rv, zero, zero
    rets
ev_num_t:
    rv, sym_t, zero
    rets
ev_numerr:
    set pptr, [str_err_num]
    call puts
    rv, zero, zero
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

; eval2: rst = (A B ...); evaluate A and B in cenv; arg1 = val A, arg2 = val B.
; The unevaluated B-expression and the evaluated A are kept on the data stack
; across the nested evals, so a collection there finds them.
eval2:
    enter
    arg1, rst, zero
    call cadr                      ; B expr
    push dstk, rv
    arg1, rst, zero
    call car                       ; A expr
    ex, rv, zero
    call eval                      ; rv = val A
    pop dstk, ex                   ; ex = B expr
    push dstk, rv                  ; save val A
    call eval                      ; rv = val B
    pop dstk, arg1                 ; arg1 = val A
    arg2, rv, zero                 ; arg2 = val B
    rets

; untag2: if arg1 and arg2 are both fixnums set na/nb to their values and
; numok = 1; otherwise numok = 0. Leaf.
untag2:
    numok, zero, zero
    blt arg1, fixtag, u2_no
    bge arg1, sign_bias, u2_no
    blt arg2, fixtag, u2_no
    bge arg2, sign_bias, u2_no
    sub na, arg1, fixtag
    sub nb, arg2, fixtag
    numok, one, zero
    retl
u2_no:
    retl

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
; (lambda (params...) body) form; body is evaluated with params bound to args
; over the global environment.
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

; nextns: skip spaces, comments, and line boundaries (refilling via readline)
; and stop at the next significant character. On return rc = that character
; (not consumed) and deof = 0; or, when all input is exhausted, rc = 0 and
; deof = 1.
nextns:
    enter
nn_loop:
    peek_ch rc
    bz rc, nn_fill
    beq rc, [32], nn_adv           ; space
    beq rc, [59], nn_skipeol       ; ';' comment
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

; read_expr: parse one s-expression; rv = object.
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
    inc linepos
    call read_list
    rets
re_quote:
    inc linepos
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
    bnz deof, rl_endret
    beq rc, [41], rl_close
    call read_expr
    push dstk, rv                  ; save element
    call read_list                 ; rv = rest of list
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets
rl_close:
    inc linepos
    rv, zero, zero
    rets
rl_endret:
    rv, zero, zero
    rets

; read_atom: collect a token into namebuf. If it is all decimal digits, return
; a fixnum; otherwise intern it as a symbol (or nil for "nil").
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
    beq rc, [59], ra_term          ; ';'
    add nptr, namebuf_base, ni
    st nptr, rc
    inc ni
    inc linepos
    jmp ra_loop
ra_term:
    add nptr, namebuf_base, ni
    st nptr, zero                  ; null-terminate
    bz ni, ra_sym                  ; empty token -> intern (degenerate)
    ; numeric? every char must be a digit '0'..'9'
    nck, namebuf_base, zero
    ncnt, ni, zero
ra_numchk:
    ld nchr, nck
    blt nchr, [48], ra_sym         ; < '0'
    bgt nchr, [57], ra_sym         ; > '9'
    inc nck
    dec ncnt
    bnz ncnt, ra_numchk
    ; all digits: nacc = sum of digit*10^k
    nacc, zero, zero
    nck, namebuf_base, zero
    ncnt, ni, zero
ra_numacc:
    ld nchr, nck
    sub nchr, nchr, [48]           ; digit value
    mul nacc, nacc, [10]
    add nacc, nacc, nchr
    inc nck
    dec ncnt
    bnz ncnt, ra_numacc
    and nacc, nacc, mask30
    add rv, nacc, fixtag           ; tag as fixnum
    rets
ra_sym:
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

; put_uint: print mem[pfv] as unsigned decimal with NO trailing newline (unlike
; the library `print`/putdigs, which always append LF). Uses itoa to fill the
; digit buffer, then walks it most-significant-first. Non-leaf.
put_uint:
    enter
    mov pmv, pfv
    call itoa
    beq lib_digit_cnt, zero, pu_zero
    pidx, lib_digit_cnt, zero
    dec pidx
pu_loop:
    mov pdig, pidx
    tmp2, lib_digit_base, zero
    add padr, tmp2, pdig
    pu_ld+1, padr, zero
pu_ld:
    pdig, 0, zero
    add pchr, pdig, lib_ascii_0
    call putc
    beq pidx, zero, pu_done
    dec pidx
    jmp pu_loop
pu_zero:
    pchr, lib_ascii_0, zero
    call putc
pu_done:
    rets

; print_obj: write a readable representation of object `pox` to the UART.
print_obj:
    enter
    bz pox, po_nil
    bge pox, sign_bias, po_cons
    bge pox, fixtag, po_fix        ; fixnum
    pptr, pox, zero                ; symbol: name address is the symbol
    call puts
    rets
po_fix:
    sub pfv, pox, fixtag
    call put_uint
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

s_quote:     .strz "quote"
s_atom:      .strz "atom"
s_eq:        .strz "eq"
s_car:       .strz "car"
s_cdr:       .strz "cdr"
s_cons:      .strz "cons"
s_cond:      .strz "cond"
s_lambda:    .strz "lambda"
s_define:    .strz "define"
s_t:         .strz "t"
s_nil:       .strz "nil"
s_add:       .strz "+"
s_sub:       .strz "-"
s_mul:       .strz "*"
s_div:       .strz "/"
s_mod:       .strz "mod"
s_numeq:     .strz "="
s_lt:        .strz "<"
str_err_fn:  .strz "ERR: not a function\n"
str_err_num: .strz "ERR: not a number\n"
str_oom:     .strz "ERR: heap exhausted\n"

%include "../lib/subs.s"
