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
; 0x33, 0x22, 0x11 in top, mid, bot.
;
; After halt:
;   top = 0x33
;   mid = 0x22
;   bot = 0x11
;   sp  = 0x7FF

%include "../lib/core.s"

main:
    val, c11, zero
    push1, sp, zero
push1:
    0, val, zero
    dec sp

    val, c22, zero
    push2, sp, zero
push2:
    0, val, zero
    dec sp

    val, c33, zero
    push3, sp, zero
push3:
    0, val, zero
    dec sp

    inc sp
    pop1+1, sp, zero
pop1:
    top, 0, zero

    inc sp
    pop2+1, sp, zero
pop2:
    mid, 0, zero

    inc sp
    pop3+1, sp, zero
pop3:
    bot, 0, zero

    halt

val: .word 0
top: .word 0
mid: .word 0
bot: .word 0
c11: .word 0x11
c22: .word 0x22
c33: .word 0x33
