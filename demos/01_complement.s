; 01_complement.s -- complement (negate) and move-via-double-negate
;
; ULQ's one instruction is mem[D] = mem[A] - mem[B]. Setting A=zero gives
; D = 0 - mem[B], the two's-complement negation of B in a single instruction.
; A move dst <- src therefore costs two instructions: negate src into a scratch
; cell, then negate the scratch into dst.
;
; This demo loads value from a constant, computes negated = -value and
; copy = value, then jumps over a "poison" instruction to demonstrate
; unconditional jmp.
; After halt:
;   negated = 0xFFFFFFD6  (= -42 as 2's-complement)
;   value   = 42
;   copy    = 42
;   trap    = 0           (poison would set trap = 99 if executed)

%include "../lib/core.s"

main:
    value, init_42, zero

    neg negated, value
    mov copy, value

    jmp skip
    trap, init_99, zero
skip:
    halt

value:   .word 0
negated: .word 0
copy:    .word 0
trap:    .word 0
init_42: .word 42
init_99: .word 99
