; 08_stc.s -- minimal subroutine-threaded-code demo
;
; Computes 5 + 7 using stack-oriented words and prints the result (12).
; Demonstrates the stc.s layer: dpushlit, call, wenter/wexit, leaf_return,
; and interop with core.s's `push`, `pop`, `add`, and `print` macros.
; The data stack reuses `sp` from core.s.

%include "../lib/core.s"
%include "../lib/stc.s"

.org 0x38
a:      .word 0
b:      .word 0
sum:    .word 0

.org 0x80
main:
    push_lit dstk, 5
    push_lit dstk, 7
    call add_word
    call print_word
    halt

; add_word: ( a b -- a+b )  pop two values, push their sum.
add_word:
    pop dstk, a
    pop dstk, b
    add sum, a, b
    push dstk, sum
    leaf_return

; print_word: ( n -- )  pop top of stack and print it as decimal.
;   Non-leaf: `print` calls itoa/puts which clobber ra.
print_word:
    wenter
    pop dstk, a
    print a
    wexit

%include "../lib/subs.s"
