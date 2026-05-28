; char.s -- character classification macros.
;
; All macros are leaf and emit code inline (no subroutine calls). Each writes
; 0 or 1 into the named `dst` cell.

; is_digit dst, ch -- dst = 1 if '0' <= ch <= '9', else 0.
%macro is_digit dst, ch
    %gensym no_lbl, done_lbl
    blt ch, ['0'], no_lbl
    bgt ch, ['9'], no_lbl
    dst, one, zero
    jmp done_lbl
no_lbl:
    dst, zero, zero
done_lbl:
%endm

; is_alpha dst, ch -- dst = 1 if ch is 'A'..'Z' or 'a'..'z', else 0.
%macro is_alpha dst, ch
    %gensym yes_lbl, no_lbl, done_lbl
    blt ch, ['A'], no_lbl
    ble ch, ['Z'], yes_lbl
    blt ch, ['a'], no_lbl
    bgt ch, ['z'], no_lbl
yes_lbl:
    dst, one, zero
    jmp done_lbl
no_lbl:
    dst, zero, zero
done_lbl:
%endm

; is_hex dst, ch -- dst = 1 if ch is '0'..'9', 'A'..'F', or 'a'..'f', else 0.
%macro is_hex dst, ch
    %gensym yes_lbl, no_lbl, done_lbl
    blt ch, ['0'], no_lbl
    ble ch, ['9'], yes_lbl
    blt ch, ['A'], no_lbl
    ble ch, ['F'], yes_lbl
    blt ch, ['a'], no_lbl
    bgt ch, ['f'], no_lbl
yes_lbl:
    dst, one, zero
    jmp done_lbl
no_lbl:
    dst, zero, zero
done_lbl:
%endm

; is_ws dst, ch -- dst = 1 if ch is space, tab, LF, or CR, else 0.
%macro is_ws dst, ch
    %gensym yes_lbl, done_lbl
    beq ch, [0x20], yes_lbl
    beq ch, [0x09], yes_lbl
    beq ch, [0x0A], yes_lbl
    beq ch, [0x0D], yes_lbl
    dst, zero, zero
    jmp done_lbl
yes_lbl:
    dst, one, zero
done_lbl:
%endm

; to_upper dst, ch -- dst = uppercase(ch); fold 'a'..'z' to 'A'..'Z', else copy.
%macro to_upper dst, ch
    %gensym done_lbl
    mov dst, ch
    blt ch, ['a'], done_lbl
    bgt ch, ['z'], done_lbl
    sub dst, ch, [0x20]
done_lbl:
%endm
