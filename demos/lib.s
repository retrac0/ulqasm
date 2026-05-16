; lib.s -- ULQ runtime: registers, scratch cells, synthetic-instruction macros.
;
; ULQ instruction layout (4 words): [D, A, B, N]
;     mem[D] = mem[A] - mem[B]    (32-bit unsigned subtraction)
;     branch to N when mem[A] <= mem[B]   (zero result OR borrow)
;     else pc += 4
;
; A 3-field instruction "D, A, B" has implicit N = pc+4, so the branch
; condition is irrelevant -- 3-field instructions are always sequential.
; 4-field "D, A, B, N" instructions are branches when mem[A] <= mem[B].
;
; Memory model used by the demos:
;     0x00..0x1F   runtime data (registers, scratch, sp)
;     0x40..0x3FF  code (each demo `.org 0x40`)
;     0x400..0x7FF stack (sp starts at 0x7FF, grows downward)

%define UART 0xFFFFFFFA
%define HALT 0xFFFFFFFF

; --- Runtime data: boot trampoline at addr 0, then registers ---
;
; The simulator starts execution at pc=0, but we want our data there. Solution:
; the first 4 words act as both the `zero` cell and a boot instruction
; [D=0, A=0, B=0, N=main] -- writes 0 to mem[0] (harmless: zero stays 0) and
; branches to main (0 <= 0 always, since result is zero). Demos must define
; the label `main`.
.org 0
zero:   .word 0, 0, 0, main    ; addrs 0..3: zero cell + boot [0,0,0,main]
neg1:   .word 0xFFFFFFFF       ; immutable: always -1
one:    .word 1                ; immutable: always 1
r1:     .word 0
r2:     .word 0
r3:     .word 0
r4:     .word 0
r5:     .word 0
r6:     .word 0
tmp1:   .word 0                ; scratch used by macros
tmp2:   .word 0                ; scratch used by macros
ra:     .word 0                ; return address (leaf-call writes this)
ra_pos: .word 0                ; scratch for callee
sp:     .word 0x7FF            ; initial stack pointer

.org 0x40

; --- Synthetic instruction macros ---
;
; Convention: macros writing a useful result name it rD; source operands rA, rB.
; All synthetic ops cost 1-4 ULQ instructions (4-16 words).

; nop -- writes 0 to zero; no observable effect.
%macro nop
    zero, zero, zero
%endm

; neg rD, rX -- rD = -rX  (two's complement; 1 instruction)
%macro neg rD, rX
    rD, zero, rX
%endm

; mov rD, rS -- rD = rS  (negate twice through tmp1; 2 instructions)
%macro mov rD, rS
    tmp1, zero, rS
    rD, zero, tmp1
%endm

; add rD, rA, rB -- rD = rA + rB  (= rA - (-rB); 2 instructions)
%macro add rD, rA, rB
    tmp1, zero, rB
    rD, rA, tmp1
%endm

; sub rD, rA, rB -- rD = rA - rB  (1 instruction)
%macro sub rD, rA, rB
    rD, rA, rB
%endm

; inc rD -- rD = rD + 1   (= rD - (-1); 1 instruction)
%macro inc rD
    rD, rD, neg1
%endm

; dec rD -- rD = rD - 1   (1 instruction)
%macro dec rD
    rD, rD, one
%endm

; jmp tgt -- unconditional branch  (0<=0 always; 1 instruction)
%macro jmp tgt
    zero, zero, zero, tgt
%endm

; ble rA, rB, tgt -- branch if rA <= rB   (unsigned; 1 instruction)
%macro ble rA, rB, tgt
    tmp1, rA, rB, tgt
%endm

; bge rA, rB, tgt -- branch if rA >= rB   (= rB <= rA; 1 instruction)
%macro bge rA, rB, tgt
    tmp1, rB, rA, tgt
%endm

; bgt rA, rB, tgt -- branch if rA > rB   (strict; 2 instructions)
%macro bgt rA, rB, tgt
    tmp1, rA, rB, $+8       ; if rA<=rB, skip the jmp
    zero, zero, zero, tgt
%endm

; blt rA, rB, tgt -- branch if rA < rB   (strict; 4 instructions)
%macro blt rA, rB, tgt
    tmp1, rA, rB, $+8       ; if rA<=rB, check equality next
    zero, zero, zero, $+12  ; else (rA>rB) fall through past macro
    tmp1, rB, rA, $+8       ; if rB<=rA (and rA<=rB, so equal), skip jmp
    zero, zero, zero, tgt
%endm

; beq rA, rB, tgt -- branch if rA == rB   (3 instructions)
%macro beq rA, rB, tgt
    tmp1, rA, rB, $+8       ; if rA<=rB, check rB<=rA
    zero, zero, zero, $+8   ; else (rA>rB) skip past beq
    tmp1, rB, rA, tgt       ; if rB<=rA (and rA<=rB), then rA==rB
%endm

; bne rA, rB, tgt -- branch if rA != rB   (4 instructions)
%macro bne rA, rB, tgt
    tmp1, rA, rB, $+8       ; if rA<=rB, check rB<=rA
    zero, zero, zero, tgt   ; else (rA>rB), branch (not equal)
    tmp1, rB, rA, $+8       ; if rB<=rA (and rA<=rB), equal; skip jmp
    zero, zero, zero, tgt
%endm

; halt -- terminate execution   (1 instruction)
%macro halt
    HALT, zero, zero, 0
%endm
