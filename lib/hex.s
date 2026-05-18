; hex.s -- hex digit / word output and parsing.
;
; Subroutines:
;   puthex32   -- emit the 32-bit value in `hxv` as 8 hex digits, MSB first.
;   gethex_word -- parse a run of hex digits from `linebuf` at `linepos`;
;                  result in `hxv`, count of digits parsed in `hxn`.
;                  Advances `linepos` past the digits.
;
; Cells:
;   hxc   -- current input character
;   hxv   -- value (output of puthex32, input/output of gethex_word)
;   hxn   -- nybble count (set by gethex_word; loop index in puthex32)
;   hxw   -- working register for puthex32 (shifted left as nybbles emit)
;   hxra  -- saved ra (these routines are non-leaf: they call putc)
;
; Nybble extraction in puthex32 avoids the (expensive) library shift-right
; by peeling one bit at a time from the top of the word: four `bge val, mask`
; subtract-and-set steps yield a 4-bit nybble per output digit.

hxc:    .word 0
hxv:    .word 0
hxn:    .word 0
hxw:    .word 0
hxra:   .word 0

; --- puthex32: emit `hxv` as 8 hex digits (MSB-first), no newline ---

puthex32:
    hxra, ra, zero
    mov hxw, hxv
    hxn, zero, zero
ph_loop:
    pchr, zero, zero            ; pchr will accumulate the nybble (0..15)

    ble [0x80000000], hxw, ph_s8
    jmp ph_n8
ph_s8:
    sub hxw, hxw, [0x80000000]
    add pchr, pchr, [8]
ph_n8:

    ble [0x40000000], hxw, ph_s4
    jmp ph_n4
ph_s4:
    sub hxw, hxw, [0x40000000]
    add pchr, pchr, [4]
ph_n4:

    ble [0x20000000], hxw, ph_s2
    jmp ph_n2
ph_s2:
    sub hxw, hxw, [0x20000000]
    add pchr, pchr, [2]
ph_n2:

    ble [0x10000000], hxw, ph_s1
    jmp ph_n1
ph_s1:
    sub hxw, hxw, [0x10000000]
    inc pchr
ph_n1:

    ; Convert pchr (0..15) to ASCII hex digit. Lowercase a..f.
    blt pchr, [10], ph_dig
    add pchr, pchr, ['a']
    sub pchr, pchr, [10]
    jmp ph_emit
ph_dig:
    add pchr, pchr, ['0']
ph_emit:
    ra, zero, $+4, putc
    .word 0 - (ph_pc_ret)
ph_pc_ret:

    ; Shift hxw left 4 to bring the next nybble to the top.
    shl1 hxw, hxw
    shl1 hxw, hxw
    shl1 hxw, hxw
    shl1 hxw, hxw

    inc hxn
    blt hxn, [8], ph_loop

    ra, hxra, zero
    ph_ret+3, ra, zero, ph_ret
ph_ret:
    zero, zero, zero, 0

; --- gethex_word: parse hex digits from linebuf[linepos] into hxv ---
;
; On entry: linebuf and linepos as set up by lib/line.s.
; On exit: hxv holds the parsed value, hxn the number of digits consumed
; (0 if no hex digit was at the cursor), linepos advanced past the digits.

gethex_word:
    hxra, ra, zero
    hxv, zero, zero
    hxn, zero, zero
gh_loop:
    add padr, [linebuf], linepos
    gh_ld+1, padr, zero
gh_ld:
    hxc, 0, zero
    bz hxc, gh_done                 ; null terminator
    is_hex tmps, hxc
    bz tmps, gh_done                ; non-hex stops the scan

    ; Convert hex char to nybble value in hxc.
    blt hxc, ['A'], gh_dec
    blt hxc, ['a'], gh_upper
    sub hxc, hxc, ['a']
    add hxc, hxc, [10]
    jmp gh_apply
gh_upper:
    sub hxc, hxc, ['A']
    add hxc, hxc, [10]
    jmp gh_apply
gh_dec:
    sub hxc, hxc, ['0']
gh_apply:
    ; hxv = hxv * 16 + hxc
    shl1 hxv, hxv
    shl1 hxv, hxv
    shl1 hxv, hxv
    shl1 hxv, hxv
    add hxv, hxv, hxc
    inc linepos
    inc hxn
    jmp gh_loop
gh_done:
    ra, hxra, zero
    gh_ret+3, ra, zero, gh_ret
gh_ret:
    zero, zero, zero, 0
