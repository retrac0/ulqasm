; t_puts.s -- tests the generic `puts` string-output routine.
; Expected output: "hello world\n"

%include "../../lib/core.s"
%include "../../lib/stack.s"

.org 0x80
main:
    set pptr, [banner]
    call puts
    halt

banner: .strz "hello world\n"

%include "../../lib/subs.s"
