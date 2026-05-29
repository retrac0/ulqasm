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
    beq rc, [CH_SPACE], nn_adv     ; space
    beq rc, [CH_SEMI], nn_skipeol  ; ';' comment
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
    bnz deof, re_eofret
    beq rc, [CH_LPAREN], re_list    ; '('
    beq rc, [CH_RPAREN], re_rparen  ; ')'
    beq rc, [CH_QUOTE], re_quote    ; '\''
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
    rv, zero, zero
    rets
re_eofret:
    rv, zero, zero
    rets

; read_list: parse list elements until ')' or end of input. rv = list object.
read_list:
    enter
    call nextns
    bnz deof, rl_endret
    beq rc, [CH_RPAREN], rl_close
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
    rv, zero, zero
    rets

; read_atom: collect a token into namebuf. If it is all decimal digits -- with
; an optional leading '-' -- return a (signed) fixnum; otherwise intern it as a
; symbol (or nil for "nil"). A lone "-" is the subtraction operator symbol, not
; a number.
read_atom:
    enter
    ni, zero, zero
ra_loop:
    peek_ch rc
    bz rc, ra_term
    beq rc, [CH_SPACE], ra_term    ; space
    beq rc, [CH_LPAREN], ra_term   ; '('
    beq rc, [CH_RPAREN], ra_term   ; ')'
    beq rc, [CH_QUOTE], ra_term    ; '\''
    beq rc, [CH_SEMI], ra_term     ; ';'
    add nptr, namebuf_base, ni
    st nptr, rc
    inc ni
    inc linepos
    jmp ra_loop
ra_term:
    add nptr, namebuf_base, ni
    st nptr, zero                  ; null-terminate
    bz ni, ra_sym                  ; empty token -> intern (degenerate)
    ; numeric? optional leading '-', then every remaining char a digit '0'..'9'
    nsign, zero, zero
    nck, namebuf_base, zero
    ncnt, ni, zero
    ld nchr, nck
    bne nchr, [CH_MINUS], ra_numchk ; not '-': validate from the first char
    beq ni, one, ra_sym            ; a lone "-" is the subtraction symbol
    nsign, one, zero
    inc nck                        ; skip the sign for validation/accumulation
    dec ncnt
ra_numchk:
    ld nchr, nck
    blt nchr, [CH_0], ra_sym       ; < '0'
    bgt nchr, [CH_9], ra_sym       ; > '9'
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
    sub nchr, nchr, [CH_0]         ; digit value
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
