; lisp/reader.s -- the recursive-descent reader. Part of lisp.s.
; ===========================================================================
; The reader (recursive descent; refills input lines on demand)
; ===========================================================================

; nextns: skip spaces, comments, and line boundaries (refilling via readline)
; and stop at the next significant character. On return rc = that character
; (not consumed) and deof = 0; or, when all input is exhausted, rc = 0 and
; deof = 1.
nextns:
    enter
nn_loop:
    peek_ch rc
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
read_list:
    enter
    call nextns
    bnz deof, rl_endret
    beq rc, [')'], rl_close
    call read_expr
    push dstk, rv                  ; save element
    call read_list                 ; rv = rest of list
    pop dstk, arg1
    arg2, rv, zero
    call cons
    rets
rl_close:
    inc linepos
    rv, zero, zero
    rets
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
    bge ni, [127], ra_toolong
    add nptr, namebuf_base, ni
    st nptr, rc
    inc ni
    inc linepos
    jmp ra_loop
ra_term:
    add nptr, namebuf_base, ni
    st nptr, zero                  ; null-terminate
    bz ni, ra_empty
    ; numeric? optional leading '-', then every remaining char a digit '0'..'9'
    nsign, zero, zero
    nck, namebuf_base, zero
    ncnt, ni, zero
    ld nchr, nck
    bne nchr, ['-'], ra_numchk     ; not '-': validate from the first char
    beq ni, one, ra_sym            ; a lone "-" is the subtraction symbol
    nsign, one, zero
    inc nck                        ; skip the sign for validation/accumulation
    dec ncnt
ra_numchk:
    ld nchr, nck
    blt nchr, ['0'], ra_sym        ; < '0'
    bgt nchr, ['9'], ra_sym        ; > '9'
    inc nck
    dec ncnt
    bnz ncnt, ra_numchk
    ; accumulate the magnitude: nacc = sum of digit*10^k
    nacc, zero, zero
    nck, namebuf_base, zero
    ncnt, ni, zero
    bz nsign, ra_numacc            ; for a negative literal, step past the '-'
    inc nck
    dec ncnt
ra_numacc:
    ld nchr, nck
    sub nchr, nchr, ['0']          ; digit value
    mul nacc, nacc, [10]           ; radix 10 (a number, not a character)
    add nacc, nacc, nchr
    inc nck
    dec ncnt
    bnz ncnt, ra_numacc
    bz nsign, ra_numpos
    neg nacc, nacc                 ; two's-complement negate (low 30 bits kept)
ra_numpos:
    tag_fixnum rv, nacc            ; tag as fixnum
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

; read_err: report a reader error and halt (pptr already set).
read_err:
    call reader_abort
    call puts
    halt
