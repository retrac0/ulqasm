; line.s -- line-buffered input from the UART.
;
; The library owns one shared 128-byte line buffer (`linebuf`) plus a parse
; cursor (`linepos`). After calling `readline`, walk linebuf yourself or via
; helpers like `peek_ch`, `get_ch`, `skip_ws`. Hex parsing lives in hex.s
; and operates on the same buffer.
;
; Convention: linebuf is null-terminated; the newline is NOT stored. On EOF
; with an empty buffer, `lineof` is set to 1 (so the monitor's top loop can
; quit cleanly). On EOF with a partial buffer, the partial line is returned
; as if it had ended in LF.
;
; Override before %include when a larger input line is needed (e.g. the Lisp
; reader's 128-byte name buffer):
;   %define LINEBUF_SIZE 256
;   %define LINEBUF_LIMIT 255

%ifndef LINEBUF_SIZE
%define LINEBUF_SIZE 128
%endif
%ifndef LINEBUF_LIMIT
%define LINEBUF_LIMIT 127
%endif

; Cells:
;   linebuf   -- LINEBUF_SIZE-byte buffer
;   linelen   -- number of bytes in linebuf (excluding the null)
;   linepos   -- parse cursor into linebuf
;   lineof    -- set to 1 by readline on EOF with empty buffer
;   linera    -- saved ra (readline is non-leaf; skip_ws is leaf)

linebuf: .fill LINEBUF_SIZE, 0
linelen: .word 0
linepos: .word 0
lineof:  .word 0
linera:  .word 0

readline:
    linera, ra, zero
    linelen, zero, zero
    linepos, zero, zero
    lineof, zero, zero
rl_loop:
    ble [LINEBUF_LIMIT], linelen, rl_done     ; buffer full, end the line
    pchr, UART_IN, zero             ; blocking read
    bz pchr, rl_eof
    beq pchr, [10], rl_done         ; LF terminates (consumed, not stored)
    ; store pchr into linebuf[linelen]
    add padr, [linebuf], linelen
    rlst, padr, zero
rlst:
    0, pchr, zero
    inc linelen
    jmp rl_loop
rl_eof:
    ; If we got nothing at all, flag EOF and return without writing a null.
    bnz linelen, rl_done
    lineof, one, zero
    ra, linera, zero
    rl_eret+3, ra, zero, rl_eret
rl_eret:
    zero, zero, zero, 0
rl_done:
    ; Null-terminate linebuf[linelen].
    add padr, [linebuf], linelen
    rlst2, padr, zero
rlst2:
    0, zero, zero
    ra, linera, zero
    rl_ret+3, ra, zero, rl_ret
rl_ret:
    zero, zero, zero, 0

; skip_ws -- advance linepos while linebuf[linepos] is a whitespace byte.
; Stops at the null terminator. Leaf-callable (no internal calls; is_ws
; expands inline). Returns through `ra` via `retl`.

skip_ws:
sw_loop:
    add padr, [linebuf], linepos
    sw_ld+1, padr, zero
sw_ld:
    tmps, 0, zero
    bz tmps, sw_done
    is_ws swf, tmps
    bz swf, sw_done
    inc linepos
    jmp sw_loop
sw_done:
    retl

swf:    .word 0

; peek_ch dst -- dst = linebuf[linepos], without advancing the cursor.
%macro peek_ch dst
    %gensym site
    add tmps, [linebuf], linepos
    site+1, tmps, zero
site:
    dst, 0, zero
%endm

; get_ch dst -- dst = linebuf[linepos]; advance linepos.
%macro get_ch dst
    peek_ch dst
    inc linepos
%endm
