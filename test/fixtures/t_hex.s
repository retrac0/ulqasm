; t_hex.s -- tests puthex32 and gethex_word.
;
; Expected output (5 lines):
;   deadbeef
;   00000000
;   ffffffff
;   12345678
;   deadbeef           (round-trip: gethex_word parses "deadbeef" then puthex32 emits it)

%include "../../lib/core.s"
%include "../../lib/stack.s"

.org 0x40
nl: .word 10

.org 0x80
main:
    ; --- print 0xDEADBEEF ---
    set hxv, [0xDEADBEEF]
    call puthex32
    uart_put nl

    ; --- print 0 ---
    set hxv, [0]
    call puthex32
    uart_put nl

    ; --- print 0xFFFFFFFF ---
    set hxv, [0xFFFFFFFF]
    call puthex32
    uart_put nl

    ; --- print 0x12345678 ---
    set hxv, [0x12345678]
    call puthex32
    uart_put nl

    ; --- round-trip: pre-load linebuf with "deadbeef\0", parse, re-emit ---
    ; We bypass readline by writing the buffer directly.
    set linelen, [8]
    set linepos, [0]

    add padr, [linebuf], [0]
    st padr, [0x64]                  ; 'd'
    add padr, [linebuf], [1]
    st padr, [0x65]                  ; 'e'
    add padr, [linebuf], [2]
    st padr, [0x61]                  ; 'a'
    add padr, [linebuf], [3]
    st padr, [0x64]                  ; 'd'
    add padr, [linebuf], [4]
    st padr, [0x62]                  ; 'b'
    add padr, [linebuf], [5]
    st padr, [0x65]                  ; 'e'
    add padr, [linebuf], [6]
    st padr, [0x65]                  ; 'e'
    add padr, [linebuf], [7]
    st padr, [0x66]                  ; 'f'
    add padr, [linebuf], [8]
    st padr, zero                    ; null terminator

    call gethex_word                 ; hxv = 0xdeadbeef, hxn = 8
    call puthex32
    uart_put nl

    halt

%include "../../lib/subs.s"
