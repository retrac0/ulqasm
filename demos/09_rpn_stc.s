; 09_rpn_stc.s -- RPN calculator in subroutine-threaded-code style.
;
; Same external behavior as 07_rpn.s (read whitespace-delimited tokens,
; push numbers, apply +,-,*,d,x,p, halt on EOF). Restructured so every
; operation is its own word, called via `call`. Words that don't make
; further calls return with `leaf_return`; words that do use `wenter`
; on entry and `wexit` on exit to thread the return-stack chain.
;
; Example:  echo "5 7 + p" | sim 09_rpn_stc.bin   -> prints 12

%include "../lib/core.s"
%include "../lib/stc.s"

; --- per-program data --------------------------------------------------

.org 0x38
ch:          .word 0
acc:         .word 0
isdig:       .word 0
wlen:        .word 0
wb0:         .word 0
wb1:         .word 0
wb2:         .word 0
wb3:         .word 0
op:          .word 0
flag:        .word 0
ftmp:        .word 0
dig:         .word 0
wi:          .word 0
sym:         .word 0

c0:          .word 48     ; '0'
c9:          .word 57     ; '9'
cplus:       .word 43     ; '+'
cminus:      .word 45     ; '-'
cstar:       .word 42     ; '*'
c_d:         .word 100    ; 'd'
c_x:         .word 120    ; 'x'
c_p:         .word 112    ; 'p'
c_sp:        .word 32     ; ' '
c_lf:        .word 10     ; '\n'
ten:         .word 10
limtok:      .word 4
ctwo:        .word 2

.org 0x80

; --- top level ---------------------------------------------------------

main:
    call mainloop
    halt

mainloop:
    wenter
ml_loop:
    call read_char            ; ch <- next byte; flag := 1 if EOF
    ftmp, flag, zero
    bne ftmp, zero, ml_eof
    call check_ws             ; flag := 1 if ch is whitespace
    ftmp, flag, zero
    bne ftmp, zero, ml_tok
    call buffer_char          ; append ch, inc wlen, fold digit into acc
    jmp ml_loop
ml_tok:
    call try_process          ; dispatch buffered token, if any
    call clear_state
    jmp ml_loop
ml_eof:
    call try_process          ; flush a token left dangling at EOF
    wexit

; --- leaf words (no internal calls) -----------------------------------

; read_char: read one byte from UART into `ch`. flag := 1 on EOF (byte 0).
read_char:
    uart_get ch
    flag, zero, zero
    bne ch, zero, rc_done
    flag, one, zero
rc_done:
    leaf_return

; check_ws: flag := 1 if ch is space or LF, else 0.
check_ws:
    flag, zero, zero
    beq ch, c_sp, cw_yes
    beq ch, c_lf, cw_yes
    jmp cw_done
cw_yes:
    flag, one, zero
cw_done:
    leaf_return

; buffer_char: store ch into wb[wlen], inc wlen; if ch is '0'..'9',
; mark isdig=1 and fold the digit into acc (acc = acc*10 + (ch-'0')).
; Non-leaf: `mul` calls lmul which clobbers ra.
buffer_char:
    wenter
    wi, wlen, zero
    bge wi, limtok, bc_done   ; ignore overflow
    beq wi, zero, bc_st0
    beq wi, one, bc_st1
    sym, ctwo, zero
    beq wi, sym, bc_st2
    jmp bc_st3
bc_st0:
    wb0, ch, zero
    jmp bc_after
bc_st1:
    wb1, ch, zero
    jmp bc_after
bc_st2:
    wb2, ch, zero
    jmp bc_after
bc_st3:
    wb3, ch, zero
bc_after:
    inc wlen
    bge ch, c0, bc_maybedig
    jmp bc_done
bc_maybedig:
    bgt ch, c9, bc_done
    isdig, one, zero
    sub dig, ch, c0
    acc, acc, zero
    mul acc, acc, ten
    add acc, acc, dig
bc_done:
    wexit

; clear_state: reset per-token state (wlen, acc, isdig).
clear_state:
    wlen, zero, zero
    acc, zero, zero
    isdig, zero, zero
    leaf_return

; --- data-stack primitives (leaf) -------------------------------------

do_push:                        ; ( -- acc )
    push dstk, acc
    leaf_return

do_add:                         ; ( a b -- a+b )
    pop dstk, op
    pop dstk, acc
    add acc, acc, op
    push dstk, acc
    leaf_return

do_sub:                         ; ( a b -- a-b )
    pop dstk, op
    pop dstk, acc
    sub acc, acc, op
    push dstk, acc
    leaf_return

do_dup:                         ; ( a -- a a )
    peek dstk, acc
    push dstk, acc
    leaf_return

do_drop:                        ; ( a -- )
    pop dstk, acc
    leaf_return

; --- non-leaf primitives (call into lmul/itoa/puts) -------------------

do_mul:                         ; ( a b -- a*b )
    wenter
    pop dstk, op
    pop dstk, acc
    mul acc, acc, op
    push dstk, acc
    wexit

do_print:                       ; ( a -- )
    wenter
    pop dstk, acc
    print acc
    wexit

; --- token dispatcher -------------------------------------------------

try_process:
    wenter
    wi, wlen, zero
    beq wi, zero, tp_done       ; empty buffer — nothing to do
    wi, isdig, zero
    beq wi, zero, tp_op
    call do_push                ; buffered token was a number
    jmp tp_done
tp_op:
    wi, wlen, zero
    bne wi, one, tp_done        ; only single-char operators
    wi, wb0, zero
    sym, cplus, zero
    beq wi, sym, tp_add
    sym, cminus, zero
    beq wi, sym, tp_sub
    sym, cstar, zero
    beq wi, sym, tp_mul
    sym, c_d, zero
    beq wi, sym, tp_dup
    sym, c_x, zero
    beq wi, sym, tp_drop
    sym, c_p, zero
    beq wi, sym, tp_print
    jmp tp_done
tp_add:
    call do_add
    jmp tp_done
tp_sub:
    call do_sub
    jmp tp_done
tp_mul:
    call do_mul
    jmp tp_done
tp_dup:
    call do_dup
    jmp tp_done
tp_drop:
    call do_drop
    jmp tp_done
tp_print:
    call do_print
tp_done:
    wexit

%include "../lib/subs.s"
