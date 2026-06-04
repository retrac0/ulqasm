; lisp/primio.s -- bridge primitives that let the reader and printer be written
; in Lisp. Part of lisp.s (assemble that, not this).
;
; Two bridges to assembly facilities the Lisp layer cannot otherwise reach:
;
;   * the GC'd symbol arena -- chars<->symbol marshal a list of fixnum char
;     codes to/from an interned symbol (a symbol value IS the address of its
;     NUL-terminated name; see printer.s / symbols.s);
;   * the shared input cursor -- peek-char/read-char/read-line! read characters
;     from the same linebuf/linepos the assembly reader uses, so a Lisp reader
;     and the REPL never fight over the byte stream (unlike getc, which reads
;     UART_IN raw).
;
; Characters are fixnums here (MacLisp overloading), so no char<->int is needed.

; ===========================================================================
; symbol <-> chars
; ===========================================================================

; (chars->symbol lst) -- lst is a list of fixnum char codes; intern it and
; return the symbol. (The reader handles the "nil" spelling and the empty token
; itself; this just marshals and interns.)
EVAL_UNARY1 ev_chars_to_symbol, do_chars_to_symbol

; do_chars_to_symbol: arg1 = char-code list -> interned symbol in rv. No cons,
; so no GC; intern copies into SYMARENA. Non-leaf (car/cdr/intern).
do_chars_to_symbol:
    enter
    ni, zero, zero                 ; namebuf write index
dcs_loop:
    bncons arg1, dcs_done          ; nil or improper tail: end of name
    call car                       ; rv = char fixnum (arg1 unchanged; car is leaf)
    bge ni, [NAMEBUF_MAX], dcs_toolong
    sub nchr, rv, fixtag           ; untag to a raw code
    add nptr, namebuf_base, ni
    st nptr, nchr
    inc ni
    call cdr                       ; rv = cdr(arg1)
    arg1, rv, zero
    jmp dcs_loop
dcs_done:
    add nptr, namebuf_base, ni
    st nptr, zero                  ; NUL-terminate
    nameptr, namebuf_base, zero
    call intern
    rets
dcs_toolong:
    set pptr, [str_err_token]
    jmp raise

; (symbol->chars sym) -- return a fresh list of the fixnum char codes of sym's
; name. A non-symbol yields nil (the Lisp printer type-checks first).
EVAL_UNARY1 ev_symbol_to_chars, do_symbol_to_chars

; do_symbol_to_chars: arg1 = symbol -> list in rv. The symbol value is the name
; address in the (immovable) arena, so it survives collection; the accumulator
; lives in arg2 (a root) across each cons. Built tail-first (the string reader is
; now in Lisp; see reader.lisp rdr-string).
do_symbol_to_chars:
    enter
    bz arg1, dsc_nil               ; nil is not a symbol
    bge arg1, fixtag, dsc_nil      ; fixnum/cons is not a symbol
    add nptr, arg1, ram_base       ; symbol offset +RAM_BASE -> name address (stable across GC)
    ni, zero, zero
    nacc, nptr, zero               ; length-walk pointer (physical)
dsc_len:
    ld nchr, nacc
    bz nchr, dsc_build
    inc nacc
    inc ni
    jmp dsc_len
dsc_build:
    arg2, zero, zero               ; accumulator = nil (root)
dsc_loop:
    bz ni, dsc_finish
    dec ni
    add nacc, nptr, ni             ; address of char ni
    ld nchr, nacc
    tag_fixnum arg1, nchr          ; arg1 = fixnum char (immediate)
    call cons                      ; rv = (cons char acc)
    arg2, rv, zero                 ; acc = rv (kept in a root across the next cons)
    jmp dsc_loop
dsc_finish:
    rv, arg2, zero
    rets
dsc_nil:
    rv, zero, zero
    rets

; ===========================================================================
; character input over the shared line buffer (linebuf / linepos)
; ===========================================================================

; (peek-char) -- the current character as a fixnum, without consuming it, or
; fixnum 0 at the end of the current line (no refill). Use read-line! to cross
; to the next line.
ev_peek_char:
    bge linepos, linelen, epc_eol
    peek_ch nchr
    tag_fixnum rv, nchr
    ev_rets
epc_eol:
    rv, fixtag, zero               ; fixnum 0
    ev_rets

; (read-char) -- like peek-char but consume the character (advance linepos).
ev_read_char:
    bge linepos, linelen, erc_eol
    peek_ch nchr
    inc linepos
    tag_fixnum rv, nchr
    ev_rets
erc_eol:
    rv, fixtag, zero               ; fixnum 0
    ev_rets

; (read-line!) -- refill the shared line buffer. Returns the eof object at end
; of input (also latching srcend so the REPL quits); otherwise resets linepos
; and returns the new line's length as a fixnum (0 for a blank line). Meaningful
; only once the current line is exhausted.
ev_read_line:
    bnz srcend, erl_eof
    call readline
    bnz lineof, erl_seteof
    linepos, zero, zero
    nacc, linelen, zero
    tag_fixnum rv, nacc
    ev_rets
erl_seteof:
    srcend, one, zero
erl_eof:
    rv, sym_eof, zero
    ev_rets

; ===========================================================================
; eof object
; ===========================================================================

; (eof-object? x) -- true iff x is the eof object returned by read-char /
; read-line! at end of input.
EVAL_UNARY1 ev_eof_objectq, do_eof_objectq
do_eof_objectq:
    beq arg1, sym_eof, do_true
    jmp do_false

; ===========================================================================
; REPL read-switch
; ===========================================================================

; (use-lisp-reader) -- latch lisp_reader_on so repl_loop reads each subsequent
; form by evaluating (read) (the Lisp reader) instead of the asm read_expr. The
; bootstrap libraries (harness/prelude/reader.lisp/printer.lisp) load first under
; the asm reader; this marker, evaluated once after them, hands the rest of the
; input stream (the rich-syntax test suites and user forms) to the Lisp reader.
ev_use_lisp_reader:
    lisp_reader_on, one, zero
    rv, zero, zero
    ev_rets
