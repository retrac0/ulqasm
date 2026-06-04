; 10_fib.s -- recursive Fibonacci on the subroutine-threaded-code layer.
;
; Computes fib(10) = 55 by recursion and prints the result. Demonstrates:
;   - STC call / enter / rets cooperating with deep recursion
;   - the return stack carrying continuations across nested calls
;   - the data stack doubling as scratch storage so the live `n` survives
;     across a recursive call that would otherwise clobber the cell
;
; fib(n):
;     if n < 2: return n
;     return fib(n-1) + fib(n-2)

%include "../lib/core.s"
%include "../lib/stack.s"

.org RAM_BASE + 0x40
n:      .word 0
t:      .word 0
r1:     .word 0
r2:     .word 0
result: .word 0

.org RAM_BASE + 0x80
main:
    push dstk, [10]
    call fib
    call print_word
    halt

; fib: ( n -- fib(n) )
;
; Pops n. For n < 2 pushes n. Otherwise stashes the live n on the data
; stack across the fib(n-1) call, then stashes fib(n-1) across the
; fib(n-2) call, then sums the two results and pushes that.
fib:
    enter
    pop dstk, n
    blt n, [2], fib_base
    sub t, n, one
    push dstk, n        ; save n across the first recursive call
    push dstk, t        ; arg: n-1
    call fib
    pop dstk, r1        ; r1 = fib(n-1)
    pop dstk, n         ; restore n
    sub t, n, [2]
    push dstk, r1       ; save fib(n-1) across the second recursive call
    push dstk, t        ; arg: n-2
    call fib
    pop dstk, r2        ; r2 = fib(n-2)
    pop dstk, r1        ; restore fib(n-1)
    add result, r1, r2
    push dstk, result
    jmp fib_done
fib_base:
    push dstk, n
fib_done:
    rets

; print_word: ( n -- )  pop top of stack and print as decimal.
print_word:
    enter
    pop dstk, n
    print n
    rets

%include "../lib/subs.s"
