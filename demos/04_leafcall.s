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
; This demo calls abs_func with r1 = -10 and verifies r1 = 10 after return.
; After halt: r1 (addr 6) = 10.
;
; Note: the call_neg constant embeds an absolute return address. The demo is
; flat-binary-only -- it would not survive linker relocation as written.

%include "lib.s"

main:
    r1, neg_10, zero                ; r1 = 0xFFFFFFF6 (= -10 as 2's complement)

    ; ----- single-instruction leaf call -----
callsite:
    ra, zero, call_neg, abs_func    ; ra <- callsite+4; branch to abs_func

    ; control returns here, with r1 = |original r1| = 10
    halt

; ----- abs_func: r1 = |r1| treating r1 as signed 32-bit -----
; If r1's high bit is set (r1 >= 0x80000000 unsigned), negate it. Else leave alone.
abs_func:
    bge r1, sign_bit, do_neg        ; r1 >= 0x80000000 -> negative -> negate
    jmp do_ret
do_neg:
    neg r1, r1                      ; r1 = -r1
do_ret:
    ; --- 2-instruction return ---
    ; Patch ret_jmp's N field (word ret_jmp+3) with the return address in ra,
    ; then execute ret_jmp which always branches to that patched N.
    ret_jmp+3, ra, zero, ret_jmp
ret_jmp:
    zero, zero, zero, 0             ; N patched at runtime; 0<=0 always branches

; ----- data: kept out of the executable path -----
call_neg: .word 0 - (callsite + 4)  ; assembly-time constant
sign_bit: .word 0x80000000
neg_10:   .word -10                 ; assembles to 0xFFFFFFF6
