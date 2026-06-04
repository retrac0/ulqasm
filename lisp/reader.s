; lisp/reader.s -- the recursive-descent reader. Part of lisp.s.
; ===========================================================================
; The reader (recursive descent; refills input lines on demand)
; ===========================================================================

; bnletter rX, tgt -- branch to tgt if rX is NOT an ASCII letter [A-Za-z].
; Used by the #\ character-literal reader to tell a single-char literal from a
; named one (#\space etc).
%macro bnletter rX, tgt
    %gensym isl
    blt rX, ['A'], tgt
    ble rX, ['Z'], isl
    blt rX, ['a'], tgt
    bgt rX, ['z'], tgt
isl:
%endm

; nextns: skip spaces, comments, and line boundaries (refilling via readline)
; and stop at the next significant character. On return rc = that character
; (not consumed) and deof = 0; or, when all input is exhausted, rc = 0 and
; deof = 1.
nextns:
    enter
nn_loop:
    bge linepos, linelen, nn_fill  ; end of buffer (robust even if linebuf is
    peek_ch rc                     ; stale after an empty EOF line -- see readline)
    bz rc, nn_fill
    beq rc, [' '], nn_adv          ; space
    beq rc, [';'], nn_skipeol      ; comment
    deof, zero, zero
    rets
nn_adv:
    inc linepos
    jmp nn_loop
nn_skipeol:
    peek_ch rc
    bz rc, nn_fill
    inc linepos
    jmp nn_skipeol
nn_fill:
    bnz srcend, nn_eof
    call readline
    bnz lineof, nn_seteof
    linepos, zero, zero
    jmp nn_loop
nn_seteof:
    srcend, one, zero
nn_eof:
    rc, zero, zero
    deof, one, zero
    rets

; nextns_list: like nextns, but used while reading the elements of a list. A
; completely empty input line (linelen == 0) encountered before the closing ')'
; terminates the list as UNCLOSED (deof = 1) instead of being skipped. This makes
; a stray unclosed paren raise promptly -- so error recovery preserves the
; following top-level forms -- while ordinary multi-line forms, whose
; continuation lines are non-empty, still span lines. On a significant char:
; rc = that character (not consumed), deof = 0. At EOF or an empty continuation
; line: rc = 0, deof = 1 (the caller raises "unclosed list").
nextns_list:
    enter
nnl_loop:
    bge linepos, linelen, nnl_fill
    peek_ch rc
    bz rc, nnl_fill
    beq rc, [' '], nnl_adv
    beq rc, [';'], nnl_skipeol
    deof, zero, zero
    rets
nnl_adv:
    inc linepos
    jmp nnl_loop
nnl_skipeol:
    bge linepos, linelen, nnl_fill
    peek_ch rc
    bz rc, nnl_fill
    inc linepos
    jmp nnl_skipeol
nnl_fill:
    bnz srcend, nnl_eof
    call readline
    bnz lineof, nnl_seteof
    bz linelen, nnl_eof            ; empty continuation line: list boundary
    linepos, zero, zero
    jmp nnl_loop
nnl_seteof:
    srcend, one, zero
nnl_eof:
    rc, zero, zero
    deof, one, zero
    rets

; read_expr: parse one s-expression; rv = object.
read_expr:
    enter
    call nextns
    bnz deof, re_eof
    beq rc, ['('], re_list
    beq rc, [')'], re_rparen
    beq rc, ['\''], re_quote
    beq rc, ['#'], re_sharp
    beq rc, ['"'], re_string
    call read_atom
    rets
re_list:
    inc linepos
    call read_list
    rets
re_quote:
    inc linepos
    call read_expr
    arg1, rv, zero
    arg2, zero, zero
    call cons                      ; (E)
    arg1, sym_quote, zero
    arg2, rv, zero
    call cons                      ; (quote E)
    rets
re_sharp:
    inc linepos
    call nextns
    bnz deof, re_eof
    beq rc, [';'], re_sharp_scom
    beq rc, ['\\'], re_sharp_char
    beq rc, ['x'], re_sharp_hex
    beq rc, ['X'], re_sharp_hex
    set pptr, [str_err_sharp]
    jmp read_err
re_sharp_scom:
    inc linepos
    call read_expr                 ; discard (R7RS #; comment)
    call read_expr                 ; read the real form
    rets
re_rparen:
    inc linepos
    set pptr, [str_err_rparen]
    jmp read_err
re_eof:
    set pptr, [str_err_eof]
    jmp read_err
; read_list: parse list elements until ')' or end of input. rv = list object.
; nextns_list refills across non-empty lines (so lists may span lines, e.g. a
; multiline define in the prelude) but treats an empty line or EOF before ')'
; as an unclosed list.
read_list:
    enter
    call nextns_list
    bnz deof, rl_endret
    beq rc, [')'], rl_empty
    call read_expr
    push dstk, rv                  ; save element
    call nextns_list
    bnz deof, rl_pop_err
    beq rc, [')'], rl_one
    beq rc, ['.'], rl_dot
    call read_list                 ; rv = rest of list
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets
rl_empty:
    inc linepos
    rv, zero, zero
    rets
rl_one:
    inc linepos
    pop dstk, arg1
    arg2, zero, zero
    call cons
    rets
rl_dot:
    inc linepos
    call read_expr                 ; rv = dotted tail
    push dstk, rv                  ; save tail
    call nextns_list
    bne rc, [')'], rl_dot_err
    inc linepos
    pop dstk, arg2                 ; arg2 = tail
    pop dstk, arg1                 ; arg1 = head
    call cons
    rets
rl_pop_err:
    drop dstk
    jmp rl_endret
rl_dot_err:
    drop dstk
    drop dstk
    set pptr, [str_err_dot]
    jmp read_err
rl_endret:
    set pptr, [str_err_unclosed]
    jmp read_err

; read_atom: collect a token into namebuf. If it is all decimal digits -- with
; an optional leading '-' -- return a (signed) fixnum; otherwise intern it as a
; symbol (or nil for "nil"). A lone "-" is the subtraction operator symbol, not
; a number.
read_atom:
    enter
    ni, zero, zero
ra_loop:
    bge linepos, linelen, ra_term
    peek_ch rc
    bz rc, ra_term
    beq rc, [' '], ra_term
    beq rc, [')'], ra_term
    beq rc, ['('], ra_term
    beq rc, ['\''], ra_term
    beq rc, [';'], ra_term
    beq rc, ['.'], ra_term
    bge ni, [127], ra_toolong
    add nptr, namebuf_base, ni
    st nptr, rc
    inc ni
    inc linepos
    jmp ra_loop
ra_term:
    add nptr, namebuf_base, ni
    st nptr, zero
    bz ni, ra_empty
    nsign, zero, zero
    nck, namebuf_base, zero
    ncnt, ni, zero
    ld nchr, nck
    bne nchr, ['-'], ra_numchk
    beq ni, one, ra_sym
    nsign, one, zero
    inc nck
    dec ncnt
ra_numchk:
    ld nchr, nck
    blt nchr, ['0'], ra_sym
    bgt nchr, ['9'], ra_sym
    inc nck
    dec ncnt
    bnz ncnt, ra_numchk
    nacc, zero, zero
    nck, namebuf_base, zero
    ncnt, ni, zero
    bz nsign, ra_numacc
    inc nck
    dec ncnt
ra_numacc:
    ld nchr, nck
    sub nchr, nchr, ['0']
    mul nacc, nacc, [10]
    add nacc, nacc, nchr
    inc nck
    dec ncnt
    bnz ncnt, ra_numacc
    bz nsign, ra_numpos
    neg nacc, nacc
ra_numpos:
    tag_fixnum rv, nacc
    rets
ra_sym:
    nameptr, namebuf_base, zero
    call intern
    beq rv, sym_nil, ra_isnil
    rets
ra_isnil:
    rv, zero, zero
    rets
ra_empty:
    set pptr, [str_err_empty]
    jmp read_err
ra_toolong:
    bge linepos, linelen, ra_toolong_err
    peek_ch rc
    bz rc, ra_toolong_err
    beq rc, [' '], ra_toolong_err
    beq rc, ['('], ra_toolong_err
    beq rc, [')'], ra_toolong_err
    beq rc, ['\''], ra_toolong_err
    beq rc, [';'], ra_toolong_err
    beq rc, ['.'], ra_toolong_err
    inc linepos
    jmp ra_toolong
ra_toolong_err:
    set pptr, [str_err_token]
    jmp read_err

; re_sharp_char: parse a #\ character literal. `#` and the following `\` have
; both been seen (linepos sits just past the `\`). Returns a fixnum (the char
; code) in rv -- a character IS a fixnum here (MacLisp-style overloading), so it
; self-evaluates and needs no quote. A single char (#\A, #\(, #\space-byte) is
; its own code; a multi-letter run (#\space, #\newline, ...) is looked up by name.
re_sharp_char:
    inc linepos                    ; consume the backslash (nextns left it at linepos)
    peek_ch rc                     ; first char of the literal (raw, no ws skip)
    bz rc, rsc_bad                 ; #\ at end of line
    inc linepos                    ; consume it
    nacc, rc, zero                 ; default code: the char itself
    bnletter rc, rsc_emit          ; non-letter -> single-char literal
    peek_ch nchr                   ; lookahead
    bnletter nchr, rsc_emit        ; letter not followed by a letter -> single
    st namebuf_base, rc            ; named char: namebuf[0] = first letter
    ni, one, zero
rsc_name_loop:
    peek_ch nchr
    bnletter nchr, rsc_name_end
    bge ni, [NAMEBUF_MAX], rsc_name_end
    add nptr, namebuf_base, ni
    st nptr, nchr
    inc ni
    inc linepos
    jmp rsc_name_loop
rsc_name_end:
    add nptr, namebuf_base, ni
    st nptr, zero                  ; NUL-terminate the collected name
    call char_name                 ; sets nacc = code, or raises str_err_char
rsc_emit:
    tag_fixnum rv, nacc
    rets
rsc_bad:
    set pptr, [str_err_char]
    jmp read_err

; re_sharp_hex: parse a #x / #X hexadecimal literal into a fixnum. The `#` and the
; `x` have been seen (linepos sits at the `x`). An optional leading `-` is allowed
; (#x-1f). At least one hex digit is required; an empty or malformed literal raises
; str_err_sharp. Digits are [0-9A-Fa-f]; the run ends at whitespace, a delimiter,
; or end of line -- the same terminators read_atom uses.
re_sharp_hex:
    inc linepos                    ; consume the x/X (nextns left it at linepos)
    nsign, zero, zero
    peek_ch rc
    bne rc, ['-'], rsh_first
    nsign, one, zero
    inc linepos                    ; consume the sign
rsh_first:
    nacc, zero, zero
    ni, zero, zero                 ; hex-digit count
rsh_loop:
    bge linepos, linelen, rsh_term
    peek_ch rc
    bz rc, rsh_term
    beq rc, [' '], rsh_term
    beq rc, ['('], rsh_term
    beq rc, [')'], rsh_term
    beq rc, ['\''], rsh_term
    beq rc, [';'], rsh_term
    beq rc, ['.'], rsh_term
    blt rc, ['0'], rsh_bad
    ble rc, ['9'], rsh_d09
    blt rc, ['A'], rsh_bad
    ble rc, ['F'], rsh_dau
    blt rc, ['a'], rsh_bad
    ble rc, ['f'], rsh_dal
    jmp rsh_bad
rsh_d09:
    sub nchr, rc, ['0']
    jmp rsh_acc
rsh_dau:
    sub nchr, rc, ['A']
    add nchr, nchr, [10]
    jmp rsh_acc
rsh_dal:
    sub nchr, rc, ['a']
    add nchr, nchr, [10]
rsh_acc:
    mul nacc, nacc, [16]
    add nacc, nacc, nchr
    inc ni
    inc linepos
    jmp rsh_loop
rsh_term:
    bz ni, rsh_bad                 ; need at least one hex digit
    bz nsign, rsh_emit
    neg nacc, nacc
rsh_emit:
    tag_fixnum rv, nacc
    rets
rsh_bad:
    set pptr, [str_err_sharp]
    jmp read_err

; char_name: namebuf holds a NUL-terminated character name; set nacc to its
; code. An unknown name raises str_err_char. Non-leaf (calls streq repeatedly).
char_name:
    enter
    sea, namebuf_base, zero
    set seb, [s_ch_space]
    call streq
    bnz rv, cn_space
    set seb, [s_ch_newline]
    call streq
    bnz rv, cn_newline
    set seb, [s_ch_tab]
    call streq
    bnz rv, cn_tab
    set seb, [s_ch_return]
    call streq
    bnz rv, cn_return
    set seb, [s_ch_null]
    call streq
    bnz rv, cn_null
    set seb, [s_ch_delete]
    call streq
    bnz rv, cn_delete
    set seb, [s_ch_escape]
    call streq
    bnz rv, cn_escape
    set seb, [s_ch_backspace]
    call streq
    bnz rv, cn_backspace
    set seb, [s_ch_alarm]
    call streq
    bnz rv, cn_alarm
    set pptr, [str_err_char]
    jmp read_err
cn_space:     set nacc, [32]
              rets
cn_newline:   set nacc, [10]
              rets
cn_tab:       set nacc, [9]
              rets
cn_return:    set nacc, [13]
              rets
cn_null:      set nacc, zero
              rets
cn_delete:    set nacc, [127]
              rets
cn_escape:    set nacc, [27]
              rets
cn_backspace: set nacc, [8]
              rets
cn_alarm:     set nacc, [7]
              rets

; re_string: parse a "..." string literal. The opening quote sits at linepos.
; A string IS a list of fixnum-chars here; to make it self-evaluating in operand
; position the result is wrapped (quote (c1 c2 ...)), mirroring re_quote. Bytes
; are gathered into namebuf first (no allocation), then consed back-to-front so a
; collection inside the build sees a well-formed partial list in arg2 (a root).
; A string may not cross an input line and is capped at NAMEBUF_MAX bytes.
re_string:
    inc linepos                    ; consume the opening quote
    ni, zero, zero
rs_loop:
    bge linepos, linelen, rs_unterm
    peek_ch rc
    bz rc, rs_unterm
    beq rc, ['"'], rs_close
    beq rc, ['\\'], rs_esc
rs_store:
    bge ni, [NAMEBUF_MAX], rs_toolong
    add nptr, namebuf_base, ni
    st nptr, rc
    inc ni
    inc linepos
    jmp rs_loop
rs_esc:
    inc linepos                    ; consume the backslash
    peek_ch rc
    bz rc, rs_unterm
    beq rc, ['n'], rs_esc_n
    beq rc, ['t'], rs_esc_t
    beq rc, ['r'], rs_esc_r
    beq rc, ['0'], rs_esc_0
    jmp rs_store                   ; \" \\ and any other escape: char as-is
rs_esc_n: set rc, [10]
          jmp rs_store
rs_esc_t: set rc, [9]
          jmp rs_store
rs_esc_r: set rc, [13]
          jmp rs_store
rs_esc_0: set rc, zero
          jmp rs_store
rs_close:
    inc linepos                    ; consume the closing quote
    rv, zero, zero                 ; acc = nil
rs_build:
    bz ni, rs_quote
    dec ni
    add nptr, namebuf_base, ni
    ld nchr, nptr                  ; raw byte (namebuf is not GC-scanned)
    arg2, rv, zero                 ; acc -- a root cell, survives the cons
    tag_fixnum arg1, nchr          ; fixnum char (immediate)
    call cons                      ; rv = (cons char acc)
    jmp rs_build
rs_quote:
    arg1, rv, zero
    arg2, zero, zero
    call cons                      ; (LIST)
    arg1, sym_quote, zero
    arg2, rv, zero
    call cons                      ; (quote LIST)
    rets
rs_unterm:
    set pptr, [str_err_string]
    jmp read_err
rs_toolong:
    set pptr, [str_err_token]
    jmp read_err

; reader_abort: skip the rest of the current input line.
reader_abort:
    enter
    linepos, linelen, zero
    rets

; read_err: discard the rest of the current line, skip any following blank
; lines (so a bad top-level form does not swallow the next real form), then
; unwind to the REPL. At EOF, set srcend so the REPL exits cleanly.
read_err:
    linepos, linelen, zero
    read_depth, zero, zero
read_err_skip:
    bnz srcend, raise
    peek_ch rc
    bnz rc, raise                  ; next non-blank line: leave it for repl_loop
    call readline
    bnz lineof, read_err_eof
    linepos, zero, zero
    jmp read_err_skip
read_err_eof:
    srcend, one, zero
    jmp raise
