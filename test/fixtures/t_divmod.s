; t_divmod.s -- tests for div/mod/idiv/imod macros.
; Prints results in decimal.
; Expected output: "3\n2\n4294967292\n4294967295\n"
;   div(17,5)=3, mod(17,5)=2, idiv(-21,5)=-4=0xFFFFFFFC, imod(-21,5)=-1=0xFFFFFFFF
%include "../../lib/core.s"

.org 0x40
result: .word 0

main:
    div result, [17], [5]         ; 17 / 5 = 3
    print result
    mod result, [17], [5]         ; 17 % 5 = 2
    print result
    idiv result, [0xFFFFFFEB], [5] ; -21 / 5 = -4 = 0xFFFFFFFC = 4294967292
    print result
    imod result, [0xFFFFFFEB], [5] ; -21 % 5 = -1 = 0xFFFFFFFF = 4294967295
    print result
    halt

%include "../../lib/subs.s"
