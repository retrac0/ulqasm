; 02_branches.s -- conditional branch macros (ble, bge, bgt, blt, beq, bne)
;
; The raw ULQ branch fires when mem[A] <= mem[B] (unsigned), which is "ble".
; Swapping operands gives bge. The strict (>, <) and equality (==, !=) macros
; chain two or more ULQ instructions through $-relative skips.
;
; This demo walks through each macro with known operands and falls through to
; the failure path if a branch goes the wrong way. After halt:
;   r3 (addr 5) = 1   on success
;   r3 (addr 5) = 99  on failure

%include "lib.s"

main:
    r1, const_10, zero          ; r1 = 10
    r2, const_20, zero          ; r2 = 20

    ble r1, r2, t_bge           ; 10 <= 20: branch
    jmp fail
t_bge:
    bge r2, r1, t_bgt           ; 20 >= 10: branch
    jmp fail
t_bgt:
    bgt r2, r1, t_blt           ; 20 > 10: branch
    jmp fail
t_blt:
    blt r1, r2, t_beq           ; 10 < 20: branch
    jmp fail
t_beq:
    beq r1, r1, t_bne           ; 10 == 10: branch
    jmp fail
t_bne:
    bne r1, r2, t_neg           ; 10 != 20: branch
    jmp fail

t_neg:
    ; --- negative tests: each branch should NOT fire ---
    bgt r1, r1, fail            ; 10 > 10  is false
    blt r1, r1, fail            ; 10 < 10  is false
    beq r1, r2, fail            ; 10 == 20 is false
    bne r1, r1, fail            ; 10 != 10 is false

    r3, const_1,  zero          ; r3 = 1 (success)
    halt

fail:
    r3, const_99, zero          ; r3 = 99 (failure)
    halt

const_10: .word 10
const_20: .word 20
const_1:  .word 1
const_99: .word 99
