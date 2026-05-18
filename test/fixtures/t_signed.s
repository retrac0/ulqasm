; t_signed.s -- tests for signed branches and signed compare.
; Expected output: "1\n0\n1\n4294967295\n"
;   blts(-1,0)=taken=1, blt(0xFFFFFFFF,0)=not_taken=0,
;   cmps(-1,0)=neg1=4294967295 (printed as unsigned)
;   (but cmps is the last so the order is: blts, blt, cmps)
;
; Also tests that unsigned blt does NOT treat 0xFFFFFFFF as negative.
%include "../../lib/core.s"

.org 0x40
result: .word 0

main:
    ; blts: signed -1 < 0 → should branch (taken)
    blts neg1, zero, blts_taken
    result, zero, zero
    jmp blts_done
blts_taken:
    result, one, zero
blts_done:
    print result

    ; blt (unsigned): 0xFFFFFFFF is NOT < 0 → should not branch
    blt neg1, zero, blt_taken
    result, zero, zero
    jmp blt_done
blt_taken:
    result, one, zero
blt_done:
    print result

    ; cmpu: [5] > [3] → 1
    cmpu result, [5], [3]
    print result

    ; cmps: signed -1 < 0 → neg1 = 0xFFFFFFFF = 4294967295
    cmps result, neg1, zero
    print result

    halt

%include "../../lib/subs.s"
