; 06_stack.s -- push and pop using a memory cell as the stack pointer
;
; Convention: write-then-decrement (sp points to the next free slot below
; the current top). Both push and pop need self-modifying code because the
; effective address is mem[sp], which lives in memory, not in the
; instruction word.
;
;   push(val): patch store.D with current sp;  mem[sp] = val;  sp = sp - 1
;   pop(rD):   sp = sp + 1;  patch load.A with current sp;  rD = mem[sp]
;
; Pushes 0x11, 0x22, 0x33; pops back three times. LIFO order means we recover
; 0x33, 0x22, 0x11 in r3, r4, r5.
;
; After halt:
;   r3 (addr 5) = 0x33
;   r4 (addr 6) = 0x22
;   r5 (addr 7) = 0x11
;   sp (addr 14) = 0x7FF        (back to initial)

%include "lib.s"

main:
    ; ===== push 0x11 =====
    r1, c11, zero                   ; r1 = 0x11
    push1, sp, zero                 ; patch push1.D with sp
push1:
    0, r1, zero                     ; mem[sp] = r1
    dec sp                          ; sp--

    ; ===== push 0x22 =====
    r1, c22, zero
    push2, sp, zero
push2:
    0, r1, zero
    dec sp

    ; ===== push 0x33 =====
    r1, c33, zero
    push3, sp, zero
push3:
    0, r1, zero
    dec sp

    ; ===== pop into r3 (expect 0x33) =====
    inc sp
    pop1+1, sp, zero
pop1:
    r3, 0, zero

    ; ===== pop into r4 (expect 0x22) =====
    inc sp
    pop2+1, sp, zero
pop2:
    r4, 0, zero

    ; ===== pop into r5 (expect 0x11) =====
    inc sp
    pop3+1, sp, zero
pop3:
    r5, 0, zero

    halt

c11: .word 0x11
c22: .word 0x22
c33: .word 0x33
