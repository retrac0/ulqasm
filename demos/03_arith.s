; 03_arith.s -- add, multiply by repeated addition, UART decimal output
;
; Addition is two ULQ instructions: A + B = A - (-B), so we first negate
; B into a scratch and then subtract that scratch from A. Multiplication
; here is the schoolbook "add A to itself B times" loop.
;
; Computes 6 * 7 = 42, then converts the result to two ASCII digits and
; prints "42\n" to the UART (memory address 0xFFFFFFFA).

%include "../lib/core.s"

main:
    a, const_6, zero
    b, const_7, zero

    prod, zero, zero
mul_loop:
    beq b, zero, mul_done
    add prod, prod, a
    dec b
    jmp mul_loop
mul_done:

    tens, zero, zero
    ten, const_10, zero
tens_loop:
    blt prod, ten, tens_done
    inc tens
    sub prod, prod, ten
    jmp tens_loop
tens_done:

    add tens, tens, ascii_0
    UART, tens, zero
    add prod, prod, ascii_0
    UART, prod, zero
    UART, ascii_lf, zero

    halt

a:        .word 0
b:        .word 0
prod:     .word 0
tens:     .word 0
ten:      .word 0
const_6:  .word 6
const_7:  .word 7
const_10: .word 10
ascii_0:  .word 48
ascii_lf: .word 10
