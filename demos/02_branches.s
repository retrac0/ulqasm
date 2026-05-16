; 02_branches.s -- conditional branch macros (ble, bge, bgt, blt, beq, bne)
;
; The raw ULQ branch fires when mem[A] <= mem[B] (unsigned), which is "ble".
; Swapping operands gives bge. The strict (>, <) and equality (==, !=) macros
; chain two or more ULQ instructions through $-relative skips.
;
; This demo walks through each macro with known operands and falls through to
; the failure path if a branch goes the wrong way. After halt:
;   status = 1   on success
;   status = 99  on failure

%include "../lib/core.s"

main:
    a, const_10, zero
    b, const_20, zero

    ble a, b, t_bge
    jmp fail
t_bge:
    bge b, a, t_bgt
    jmp fail
t_bgt:
    bgt b, a, t_blt
    jmp fail
t_blt:
    blt a, b, t_beq
    jmp fail
t_beq:
    beq a, a, t_bne
    jmp fail
t_bne:
    bne a, b, t_neg
    jmp fail

t_neg:
    bgt a, a, fail
    blt a, a, fail
    beq a, b, fail
    bne a, a, fail

    status, const_1,  zero
    halt

fail:
    status, const_99, zero
    halt

a:        .word 0
b:        .word 0
status:   .word 0
const_10: .word 10
const_20: .word 20
const_1:  .word 1
const_99: .word 99
