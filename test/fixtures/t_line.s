; t_line.s -- tests `readline` by echoing the captured line back via puts.
;
; readline reads up to LF/EOF into linebuf, null-terminates it, and we then
; treat linebuf as a strz string. The test pipes "hello world\n" in and
; expects "hello world\n" out.

%include "../../lib/core.s"
%include "../../lib/stack.s"

.org 0x40
nl: .word 10

.org 0x80
main:
    call readline
    set pptr, [linebuf]
    call puts
    uart_put nl
    halt

%include "../../lib/subs.s"
