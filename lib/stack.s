; stack.s -- generic stack operations plus the subroutine-threaded-code
; (Forth-style) discipline built on top of core.s.
;
; The `call` and `retl` macros are defined in lib/core.s (calling is
; fundamental to the machine abstraction, not specific to STC). This layer
; adds the stack primitives (`push`/`pop`/`peek`) and the return-stack
; convention (`enter`/`rets`) that lets calls nest beyond the depth of a
; single `ra` register.
;
; Macros provided:
;   push stk, val      ; push value at cell `val` onto the stack `stk`
;   pop  stk, dest     ; pop top of `stk` into cell `dest`
;   peek stk, dest     ; copy top of `stk` to `dest` (non-destructive)
;   push stk, [42]     ; push the literal 42 via litpool
;   enter              ; word prologue: push current ra onto the return stack
;   rets               ; word epilogue: pop saved ra, jump through it
;
; The stack macros are generic over the stack-pointer cell. STC programs
; use them with `dstk` (data stack) and `rstk` (return stack), defined
; below; other code can use them with `sp` (defined in core.s) or any
; user-defined pointer cell.
;
; Default stack regions (override DSTACK_TOP with %define before %include):
;   dstk: top 0x10FFF, grows downward into 0x10000..0x10FFF (4 KW)
;   rstk: top 0x11FFF, grows downward into 0x11000..0x11FFF (4 KW)
;
; The return stack is always placed one page (0x1000 words) above the data
; stack, so adjusting DSTACK_TOP moves both. core.s's `sp` at 0x400..0x7FF
; is independent; STC programs typically ignore it.
;
; The high default address keeps the stacks well clear of any reasonable
; monitor / loaded-program footprint at low addresses, even with libraries
; pulled in via subs.s.

%ifndef DSTACK_TOP
%define DSTACK_TOP 0x10FFF
%endif

; Stack pointer cells live in the gap reserved by core.s immediately above
; its runtime data.
.org 0x25
dstk:   .word DSTACK_TOP
rstk:   .word DSTACK_TOP + 0x1000

.org 0x80

; --- generic stack ops (work with any pointer cell) ---

%macro push stk, val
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

; --- subroutine-threaded-code prologue / epilogue ---

%macro enter
    push rstk, ra
%endm

%macro rets
    pop rstk, ra
    retl
%endm
