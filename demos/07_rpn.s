; 07_rpn.s -- whitespace-tokenized RPN calculator over UART
;
; Tokens are delimited by space or newline. On each delimiter the accumulated
; token is processed: decimal numbers push, + - * pop/compute/push, d dup, x drop,
; p print top. EOF (byte 0) flushes a pending token then halts.
;
; Example (type then newline):  3 4 + p  -> prints 7

%include "../lib/core.s"
%include "../lib/stack.s"

.org RAM_BASE + 0x40
wlen:     .word 0
wb0:      .word 0
wb1:      .word 0
wb2:      .word 0
wb3:      .word 0
acc:      .word 0
isdig:    .word 0
pendhalt: .word 0
ch:       .word 0
op:       .word 0
dig:      .word 0
wi:       .word 0

.org RAM_BASE + 0x80
main:
    jmp readl

readl:
    uart_get ch
    beq ch, zero, eof
    beq ch, [' '], ws
    beq ch, ['\n'], ws
    wi, wlen, zero
    bge wi, [4], readl
    beq wi, zero, stw0
    beq wi, one, stw1
    beq wi, [2], stw2
    jmp stw3
stw0:
    wb0, ch, zero
    jmp aftst
stw1:
    wb1, ch, zero
    jmp aftst
stw2:
    wb2, ch, zero
    jmp aftst
stw3:
    wb3, ch, zero
aftst:
    inc wlen
    bge ch, ['0'], dighi
    jmp readl
dighi:
    bgt ch, ['9'], readl
    isdig, one, zero
    sub dig, ch, ['0']
    acc, acc, zero
    mul acc, acc, [10]
    add acc, acc, dig
    jmp readl

ws:
    wi, wlen, zero
    beq wi, zero, readl
    jmp ontok

eof:
    pendhalt, one, zero
    wi, wlen, zero
    beq wi, zero, haltnow
    jmp ontok

ontok:
    wi, isdig, zero
    beq wi, zero, notdig
    jmp digpush
notdig:
    wi, wlen, zero
    bne wi, one, clrtok
    wi, wb0, zero
    beq wi, ['+'], doadd
    beq wi, ['-'], dosub
    beq wi, ['*'], domul
    beq wi, ['d'], dodup
    beq wi, ['x'], dodrop
    beq wi, ['p'], doprint
    jmp clrtok

digpush:
    acc, acc, zero
    push sp, acc
    jmp clrtok

doadd:
    pop sp, op
    pop sp, acc
    add acc, acc, op
    push sp, acc
    jmp clrtok

dosub:
    pop sp, op
    pop sp, acc
    sub acc, acc, op
    push sp, acc
    jmp clrtok

domul:
    pop sp, op
    pop sp, acc
    mul acc, acc, op
    push sp, acc
    jmp clrtok

dodup:
    peek sp, acc
    push sp, acc
    jmp clrtok

dodrop:
    pop sp, acc
    jmp clrtok

doprint:
    peek sp, acc
    print acc
    jmp clrtok

clrtok:
    wlen, zero, zero
    acc, zero, zero
    isdig, zero, zero
    wi, pendhalt, zero
    beq wi, zero, readl
    pendhalt, zero, zero
haltnow:
    halt

%include "../lib/subs.s"
