; stc.s -- subroutine-threaded-code (Forth-style) discipline on top of core.s.
;
; The `call` and `ret`/`leaf_return` macros are now defined in lib/core.s
; (calling is fundamental to the machine abstraction, not specific to STC).
; This layer adds the return-stack convention that lets calls nest beyond
; the depth of a single `ra` register, plus the data stack.
;
; Macros provided here:
;   wenter             ; word prologue: push current ra onto the return stack
;   wexit              ; word epilogue: pop saved ra, jump through it
;
; Stack operations come from core.s's generic macros with the stack pointer
; cell as the first argument:
;
;   push dstk, val     ; push value at cell `val` onto the data stack
;   pop  dstk, dest    ; pop top of data stack into cell `dest`
;   peek dstk, dest    ; copy top of data stack to dest (non-destructive)
;   push dstk, [42]    ; push the literal 42 via litpool
;   push rstk, ra      ; (used internally by wenter)
;   pop  rstk, ra      ; (used internally by wexit)
;
; Default stack regions (override with %define before %include "lib/stc.s"):
;   dstk: top 0xBFF, grows downward into 0x800..0xBFF
;   rstk: top 0xFFF, grows downward into 0xC00..0xFFF
;
; (core.s's `sp` at 0x400..0x7FF is independent; STC programs typically
;  ignore it.)

%ifndef DSTACK_TOP
%define DSTACK_TOP 0xBFF
%endif

%ifndef RSTACK_TOP
%define RSTACK_TOP 0xFFF
%endif

; Stack pointer cells live in the gap reserved by core.s immediately above
; its runtime data.
.org 0x25
dstk:   .word DSTACK_TOP
rstk:   .word RSTACK_TOP

.org 0x80

%macro wenter
    push rstk, ra
%endm

%macro wexit
    pop rstk, ra
    ret
%endm
