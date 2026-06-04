; 08_stc.s -- minimal subroutine-threaded-code demo
;
; Computes 5 + 7 using stack-oriented words and prints the result (12).
; Demonstrates the stack.s layer: call, enter/rets, retl, and the
; generic push/pop with the dstk pointer and litpool literals.

%include "../lib/core.s"
%include "../lib/stack.s"

.org RAM_BASE + 0x40
a:      .word 0
b:      .word 0
sum:    .word 0

.org RAM_BASE + 0x80
main:
    push dstk, [5]
    push dstk, [7]
    call add_word
    call print_word
    halt

; add_word: ( a b -- a+b )  pop two values, push their sum.
add_word:
    pop dstk, a
    pop dstk, b
    add sum, a, b
    push dstk, sum
    retl

; print_word: ( n -- )  pop top of stack and print it as decimal.
;   Non-leaf: `print` calls itoa/puts which clobber ra.
print_word:
    enter
    pop dstk, a
    print a
    rets

%include "../lib/subs.s"
