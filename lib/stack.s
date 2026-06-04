; stack.s -- generic stack operations plus the subroutine-threaded-code
; (Forth-style) discipline built on top of core.s.
;
; The `call` and `retl` macros are defined in lib/core.s (calling is
; fundamental to the machine abstraction, not specific to STC). This layer
; adds the stack primitives (`push`/`pop`/`peek`), the Forth-style stack
; words (`dup`/`drop`/`swap`/`over`/`rot`), and the return-stack convention
; (`enter`/`rets`) that lets calls nest beyond the depth of a single `ra`
; register.
;
; Macros provided:
;   push stk, val      ; push value at cell `val` onto the stack `stk`
;   pop  stk, dest     ; pop top of `stk` into cell `dest`
;   peek stk, dest     ; copy top of `stk` to `dest` (non-destructive)
;   push stk, [42]     ; push the literal 42 via litpool
;   dup  stk           ; ( a -- a a )       duplicate top
;   drop stk           ; ( a -- )           discard top
;   swap stk           ; ( a b -- b a )     swap top two
;   over stk           ; ( a b -- a b a )   copy 2nd to top
;   rot  stk           ; ( a b c -- b c a ) rotate top three
;   enter              ; word prologue: push current ra onto the return stack
;   rets               ; word epilogue: pop saved ra, jump through it
;
; The stack macros are generic over the stack-pointer cell. STC programs
; use them with `dstk` (data stack) and `rstk` (return stack), defined
; below; other code can use them with `sp` (defined in core.s) or any
; user-defined pointer cell.
;
; Default stack regions (override either with %define before %include):
;   dstk: top RAM_BASE+0x13FFFF, grows down into 0x120000..0x13FFFF (128 KW)
;   rstk: top RAM_BASE+0x15FFFF, grows down into 0x140000..0x15FFFF (128 KW)
;
; The two defaults are independent: if you override DSTACK_TOP, override
; RSTACK_TOP too to preserve any specific spatial relationship. (The
; preprocessor's %define substitution is single-pass and does not re-expand a
; define's body, so these are spelled as absolute literals rather than
; RAM_BASE+offset.)
;
; core.s's leaf `sp` (region 0x100000..0x11FFFF) is independent; STC programs
; typically ignore it.
;
; The high default addresses keep the stacks well clear of any reasonable
; monitor / loaded-program footprint, even with libraries pulled in via subs.s.

%ifndef DSTACK_TOP
%define DSTACK_TOP 0x4013FFFF
%endif

%ifndef RSTACK_TOP
%define RSTACK_TOP 0x4015FFFF
%endif

; Stack pointer cells live in the gap reserved by core.s immediately above
; its runtime data.
.org 0x40000000 + 0x25
dstk:   .word DSTACK_TOP
rstk:   .word RSTACK_TOP

; Scratch cells for the Forth-style stack words. Placed in the
; "future routine scratch" region reserved by core.s (0x38..0x3F).
.org 0x40000000 + 0x38
stk_t0: .word 0
stk_t1: .word 0
stk_t2: .word 0

.org 0x40000000 + 0x80

; --- generic stack ops (work with any pointer cell) ---

%macro push stk, val
%ifdef STACK_CHECK
    blt stk, [DSTACK_LO], stack_overflow
%endif
    $+4, stk, zero
    0, val, zero
    dec stk
%endm

%macro pop stk, dest
    inc stk
    $+5, stk, zero
    dest, 0, zero
%endm

%macro peek stk, dest
    inc stk
    $+5, stk, zero
    dest, 0, zero
    dec stk
%endm

; --- Forth-style stack words (work with any pointer cell) ---
;
; All five accept the stack-pointer cell as their single argument, so the
; same code generalises to multiple independent stacks. They use the
; dedicated `stk_t0..stk_t2` scratch cells defined above; the underlying
; push/pop/peek macros do not touch tmp1/tmp2/tmps.

; dup stk -- ( a -- a a )
;     7 instructions: peek (4) + push (3).
%macro dup stk
    peek stk, stk_t0
    push stk, stk_t0
%endm

; drop stk -- ( a -- )
;     1 instruction: stk points at the next-free slot, so a single inc
;     reclaims the top live cell without touching memory.
%macro drop stk
    inc stk
%endm

; swap stk -- ( a b -- b a )
;     12 instructions: 2 pops + 2 pushes in the order that reverses the top.
%macro swap stk
    pop  stk, stk_t0     ; t0 = b (was top)
    pop  stk, stk_t1     ; t1 = a (was 2nd)
    push stk, stk_t0     ; push b (becomes 2nd)
    push stk, stk_t1     ; push a (becomes top)
%endm

; over stk -- ( a b -- a b a )
;     7 instructions: compute the address of the 2nd-from-top, indirect-load
;     through it, push. Faster than the pop-pop-push-push-push form (15) and
;     leaves the existing top in place untouched.
%macro over stk
    tmps, stk, neg1      ; tmps = stk + 1 (addr of current top)
    tmps, tmps, neg1     ; tmps = stk + 2 (addr of 2nd-from-top)
    ld   stk_t0, tmps    ; stk_t0 = mem[stk+2] = a
    push stk, stk_t0     ; push a (now on top)
%endm

; rot stk -- ( a b c -- b c a )
;     18 instructions: 3 pops + 3 pushes in rotated order.
%macro rot stk
    pop  stk, stk_t0     ; t0 = c (top)
    pop  stk, stk_t1     ; t1 = b
    pop  stk, stk_t2     ; t2 = a
    push stk, stk_t1     ; push b (lowest of the three)
    push stk, stk_t0     ; push c (middle)
    push stk, stk_t2     ; push a (top)
%endm

; --- subroutine-threaded-code prologue / epilogue ---

%macro enter
%ifndef STACK_CHECK
    push rstk, ra
%endif
%ifdef STACK_CHECK
    blt rstk, [RSTACK_LO], stack_overflow
    $+4, rstk, zero
    0, ra, zero
    dec rstk
%endif
%endm

%macro rets
    pop rstk, ra
    retl
%endm
