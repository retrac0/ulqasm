; lisp/reader.s -- the BOOTSTRAP reader (recursive descent; refills lines on
; demand). Part of lisp.s.
; ===========================================================================
; The bootstrap reader
; ===========================================================================
;
; Deliberately minimal: just enough syntax to load the bootstrap libraries
; (harness.lisp, prelude.lisp, reader.lisp, printer.lisp) -- lists, symbols,
; signed decimal fixnums, the ' quote shorthand, ; comments, and multi-line
; spanning. There is NO #-syntax, "..." strings, #\ char literals, or dotted
; pairs here; the Lisp reader (lisp/reader.lisp) provides those for every form
; read after the (use-lisp-reader) marker flips repl_loop over to it (see
; repl.s, primio.s). The bootstrap libraries are written within this subset
; (fixnum char codes; no #, strings, named chars, or dotted pairs).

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
rl_pop_err:
    drop dstk
    jmp rl_endret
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
