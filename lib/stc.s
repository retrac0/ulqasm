; stc.s -- strict subroutine-threaded-code layer for ulq.
;
; Build on top of lib/core.s. Provides macros for a Forth-style call/return
; discipline where each entry in a word's body is exactly one ulq instruction
; that performs a leaf call, parents save their return address to a software
; return stack, and a separate data stack carries values.
;
; Macros:
;   call target        ; one-instruction leaf call to `target`
;   wenter             ; word prologue: push ra onto the return stack
;   wexit              ; word epilogue: pop ra, jump through it
;   leaf_return        ; bare ra-jump return for leaf words
;   dpushlit literal   ; push an immediate (constant or label address) to dstk
;
; Two independent stacks are provided, each with its own pointer cell. Use
; core.s's generic `push` / `pop` / `peek` macros to operate on them:
;
;   push dstk, val     ; push value at cell `val` onto the data stack
;   pop  dstk, dest    ; pop top of data stack into cell `dest`
;   peek dstk, dest    ; copy top of data stack to `dest` (non-destructive)
;
;   push rstk, ra      ; (used internally by `wenter`)
;   pop  rstk, ra      ; (used internally by `wexit`)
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

; Pointers live in the unused gap immediately above core.s's runtime data.
; core.s ends its runtime cells at address 0x24 (padr); we claim 0x25-0x26.
.org 0x25
dstk:   .word DSTACK_TOP
rstk:   .word RSTACK_TOP

.org 0x40

; --- core entries ---------------------------------------------------------

%macro call target
    %gensym ret
    ra, zero, $+4, target
    .word 0 - (ret)
ret:
%endm

%macro wenter
    push rstk, ra
%endm

; leaf_return: self-modify the next instruction's N field with `ra`, then
; execute it. Use at the end of leaf words (no internal calls) instead of
; wenter/wexit, saving 7 instructions of return-stack overhead.
%macro leaf_return
    %gensym ret_jmp
    ret_jmp+3, ra, zero, ret_jmp
ret_jmp:
    zero, zero, zero, 0
%endm

%macro wexit
    pop rstk, ra
    leaf_return
%endm

; --- data-stack literals --------------------------------------------------

; push_lit pushes an immediate value (constant or label address) onto any stack.
; The literal sits inline in the instruction stream; an unconditional jump
; skips over it.
;   push stk, lit      (3 instrs = 12 words)
;   jmp $+5            (4 words; targets one past the .word)
;   lit: .word X       (1 word)
%macro push_lit stk, literal
    %gensym lit
    push stk, lit
    zero, zero, zero, $+5
lit: .word literal
%endm
