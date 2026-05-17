; core.s -- ULQ runtime: boot data, scratch cells, synthetic-instruction macros.
;
; ULQ instruction layout (4 words): [D, A, B, N]
;     mem[D] = mem[A] - mem[B]    (32-bit unsigned subtraction)
;     branch to N when mem[A] <= mem[B]   (zero result OR borrow)
;     else pc += 4
;
; Memory model used by the demos:
;     0x00..0x2F   runtime data (scratch, sp, lib helpers)
;     0x30..0x3F   per-program data (each demo defines its own cells)
;     0x40..0x3FF  code (each demo `.org 0x40`, or higher if using 0x30 data)
;     0x400..0x7FF stack (sp starts at 0x7FF, grows downward)

%define UART 0xFFFFFFFA
%define UART_IN 0xFFFFFFFC
%define HALT 0xFFFFFFFF

; --- Runtime data: boot trampoline at addr 0, then scratch ---
;
; The simulator starts execution at pc=0. The first 4 words are the `zero`
; cell and a boot instruction [D=0, A=0, B=0, N=main]. Demos must define `main`.
.org 0
zero:   .word 0, 0, 0, main
neg1:   .word 0xFFFFFFFF
one:    .word 1
tmp1:   .word 0
tmp2:   .word 0
ra:     .word 0
sp:     .word 0x7FF
lib_ascii_0:    .word '0'
lib_ascii_space:.word 32
lib_ascii_lf:   .word 10
lib_const_10:   .word 10
lib_digit_cnt:  .word 0
lib_digit0:     .fill 12, 0
lib_digit_base: .word lib_digit0
lma:    .word 0
lmb:    .word 0
lmi:    .word 0
lmp:    .word 0
pmv:    .word 0
pdig:   .word 0
pidx:   .word 0
pchr:   .word 0
padr:   .word 0

.org 0x40

%macro nop
    zero, zero, zero
%endm

%macro neg rD, rX
    rD, zero, rX
%endm

%macro mov rD, rS
    tmp1, zero, rS
    rD, zero, tmp1
%endm

%macro add rD, rA, rB
    tmp1, zero, rB
    rD, rA, tmp1
%endm

%macro sub rD, rA, rB
    rD, rA, rB
%endm

%macro inc rD
    rD, rD, neg1
%endm

%macro dec rD
    rD, rD, one
%endm

%macro jmp tgt
    zero, zero, zero, tgt
%endm

%macro ble rA, rB, tgt
    tmp1, rA, rB, tgt
%endm

%macro bge rA, rB, tgt
    tmp1, rB, rA, tgt
%endm

%macro bgt rA, rB, tgt
    tmp1, rA, rB, $+8
    zero, zero, zero, tgt
%endm

%macro blt rA, rB, tgt
    tmp1, rA, rB, $+8
    zero, zero, zero, $+12
    tmp1, rB, rA, $+8
    zero, zero, zero, tgt
%endm

%macro beq rA, rB, tgt
    tmp1, rA, rB, $+8
    zero, zero, zero, $+8
    tmp1, rB, rA, tgt
%endm

%macro bne rA, rB, tgt
    tmp1, rA, rB, $+8
    zero, zero, zero, tgt
    tmp1, rB, rA, $+8
    zero, zero, zero, tgt
%endm

%macro halt
    HALT, zero, zero, 0
%endm

%macro uart_put r
    UART, r, zero
%endm

%macro uart_get r
    r, UART_IN, zero
%endm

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

%macro mul dst, a, b
    %gensym ret
    mov lma, a
    mov lmb, b
    ra, zero, $+4, lmul
    .word 0 - (ret)
ret:
    mov dst, lma
%endm

%macro print val
    %gensym ret1, ret
    mov pmv, val
    ra, zero, $+4, itoa
    .word 0 - (ret1)
ret1:
    ra, zero, $+4, puts
    .word 0 - (ret)
ret:
%endm
