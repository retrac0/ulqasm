; 01_complement.s -- complement (negate) and move-via-double-negate
;
; ULQ's one instruction is mem[D] = mem[A] - mem[B]. Setting A=zero gives
; D = 0 - mem[B], the two's-complement negation of B in a single instruction.
; A move rD <- rS therefore costs two instructions: negate rS into a scratch
; cell, then negate the scratch into rD.
;
; This demo loads r2 from a constant, computes r1 = -r2 and r3 = r2,
; then jumps over a "poison" instruction to demonstrate unconditional jmp.
; After halt:
;   r1 (addr 3) = 0xFFFFFFD6  (= -42 as 2's-complement)
;   r2 (addr 4) = 42
;   r3 (addr 5) = 42
;   r4 (addr 6) = 0           (poison would set r4 = 99 if executed)

%include "lib.s"

main:
    r2, init_42, zero           ; r2 = 42 (= 42 - 0)

    neg r1, r2                  ; r1 = -r2  (one instruction)
    mov r3, r2                  ; r3 = r2   (two instructions via tmp1)

    jmp skip                    ; unconditional branch (0 <= 0 is true)
    r4, init_99, zero           ; POISON: never executed
skip:
    halt

init_42: .word 42
init_99: .word 99
