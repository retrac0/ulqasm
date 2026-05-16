; 03_arith.s -- add, multiply by repeated addition, UART decimal output
;
; Addition is two ULQ instructions: rA + rB = rA - (-rB), so we first negate
; rB into a scratch and then subtract that scratch from rA. Multiplication
; here is the schoolbook "add rA to itself rB times" loop.
;
; Computes 6 * 7 = 42, then converts the result to two ASCII digits and
; prints "42\n" to the UART (memory address 0xFFFFFFFA).

%include "lib.s"

main:
    r1, const_6, zero           ; r1 = 6
    r2, const_7, zero           ; r2 = 7

    ; r4 = r1 * r2 = 6 * 7 via repeated add
    r4, zero, zero              ; r4 = 0
mul_loop:
    beq r2, zero, mul_done      ; while (r2 != 0)
    add r4, r4, r1              ;   r4 += r1
    dec r2                      ;   r2--
    jmp mul_loop
mul_done:
    ; r4 == 42, r2 == 0

    ; --- decimal print: tens digit then ones digit ---
    ; r5 = tens count; subtract 10 from r4 until r4 < 10
    r5, zero, zero
    r6, const_10, zero          ; r6 = 10 (loop constant)
tens_loop:
    blt r4, r6, tens_done       ; r4 < 10  -> stop
    inc r5
    sub r4, r4, r6              ; r4 -= 10
    jmp tens_loop
tens_done:
    ; r5 = tens digit (4), r4 = ones digit (2)

    add r5, r5, ascii_0         ; tens digit + '0'
    UART, r5, zero              ; write tens char
    add r4, r4, ascii_0         ; ones digit + '0'
    UART, r4, zero              ; write ones char
    UART, ascii_lf, zero        ; write newline

    halt

const_6:  .word 6
const_7:  .word 7
const_10: .word 10
ascii_0:  .word 48              ; '0'
ascii_lf: .word 10              ; '\n'
