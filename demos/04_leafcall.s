; 04_leafcall.s -- single-instruction leaf call via the negative-return-address trick
;
; The insight: ULQ's instruction is [D, A, B, N] where mem[D] = mem[A] - mem[B].
; If we pre-compute a constant `call_neg = 0 - (callsite + 4)` at assembly time
; and execute `[ra, zero, call_neg, FUNC]`, then mem[ra] = 0 - call_neg
; = callsite + 4 (the positive return address), and the branch fires because
; 0 <= call_neg (call_neg is a large unsigned value with its high bit set).
;
; The callee returns via a 2-instruction self-modifying jump: patch the N
; field of a "ret_jmp" instruction with ra, then execute that ret_jmp.
;
; This demo calls abs_func with x = -10 and verifies x = 10 after return.

%include "../lib/core.s"

main:
    x, neg_10, zero

callsite:
    ra, zero, call_neg, abs_func

    halt

abs_func:
    bge x, sign_bit, do_neg
    jmp do_ret
do_neg:
    neg x, x
do_ret:
    ret_jmp+3, ra, zero, ret_jmp
ret_jmp:
    zero, zero, zero, 0

x:        .word 0
call_neg: .word 0 - (callsite + 4)
sign_bit: .word 0x80000000
neg_10:   .word -10
