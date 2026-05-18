; t_shifts.s -- tests for shl/shr/sar macros.
; Prints results in decimal; expected output: "8\n1\n2\n4294967294\n"
%include "../../lib/core.s"

.org 0x40
result: .word 0

main:
    shl result, [1], [3]           ; 1 << 3 = 8
    print result
    shr result, [8], [3]           ; 8 >> 3 = 1 (logical)
    print result
    sar result, [8], [2]           ; 8 >>s 2 = 2 (positive, same as shr)
    print result
    sar result, [0xFFFFFFF8], [2]  ; -8 >>s 2 = -2 = 0xFFFFFFFE = 4294967294
    print result
    halt

%include "../../lib/subs.s"
