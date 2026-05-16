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
;     0x00..0x2F   runtime data (scratch, sp, lib helpers)
;     0x30..0x3F   per-program data (each demo defines its own cells)
;     0x40..0x3FF  code (each demo `.org 0x40`, or higher if using 0x30 data)
;     0x400..0x7FF stack (sp starts at 0x7FF, grows downward)

%define UART 0xFFFFFFFA
%define UART_IN 0xFFFFFFFC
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
tmp1:   .word 0                ; scratch used by macros
tmp2:   .word 0                ; scratch used by macros
ra:     .word 0                ; return address (leaf-call writes this)
sp:     .word 0x7FF            ; initial stack pointer
lib_ascii_0:    .word 48
lib_ascii_space:.word 32
lib_ascii_lf:   .word 10
lib_const_10:   .word 10
lib_digit_cnt:  .word 0
lib_digit0:     .fill 12, 0
lib_digit_base: .word lib_digit0
lma:    .word 0                ; lmul: multiplicand / product
lmb:    .word 0                ; lmul: multiplier
lmi:    .word 0                ; lmul: running multiplicand copy
lmp:    .word 0                ; lmul: accumulator
pmv:    .word 0                ; pint: value to print
pdig:   .word 0                ; pint: digit / remainder scratch
pidx:   .word 0                ; pint: loop index
pchr:   .word 0                ; pint: UART character
padr:   .word 0                ; pint: indirect address scratch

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

; uart_put r -- write low byte of mem[r] to UART out
%macro uart_put r
    UART, r, zero
%endm

; uart_get r -- read next input byte into mem[r] (0 at EOF)
%macro uart_get r
    r, UART_IN, zero
%endm

; Stack macros (stk is the stack-pointer cell; grows down).
; Effective addresses are mem[mem[stk]]; patch trampolines (see demos/06_stack.s).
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

; Leaf-call helpers (see demos/04_leafcall.s). One return label each.
%macro mul ret, dst, a, b
    mov lma, a
    mov lmb, b
    ra, zero, $+4, lmul
    .word 0 - (ret)
ret:
    mov dst, lma
%endm

%macro print ret, val
    mov pmv, val
    ra, zero, $+4, pint
    .word 0 - (ret)
ret:
%endm
