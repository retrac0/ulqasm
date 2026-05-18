; t_bitwise.s -- tests for and/or/xor/not/eq/neq macros.
; Prints results in decimal; expected output: "8\n12\n10\n4294967295\n1\n0\n1\n0\n"
%include "../../lib/core.s"

.org 0x40
result: .word 0

main:
    and result, [12], [10]       ; 1100 & 1010 = 1000 = 8
    print result
    or  result, [8], [4]         ; 1000 | 0100 = 1100 = 12
    print result
    xor result, [15], [5]        ; 1111 ^ 0101 = 1010 = 10
    print result
    not result, zero             ; ~0 = 0xFFFFFFFF = 4294967295
    print result
    eq  result, [5], [5]         ; 5 == 5 → 1
    print result
    eq  result, [5], [3]         ; 5 == 3 → 0
    print result
    neq result, [5], [3]         ; 5 != 3 → 1
    print result
    neq result, [5], [5]         ; 5 != 5 → 0
    print result
    halt

%include "../../lib/subs.s"
