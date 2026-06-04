; 12_monitor.s -- interactive machine-language monitor for ULQ.
;
; A KIM-1/Apple-II-style monitor that runs under the simulator. Reads a line
; from UART, parses a command word, dispatches. Command names may be
; abbreviated to any unique prefix (e.g. `du`, `di`, `su`, `g`); see
; `dispatch` and `cmdtbl`. All operands are hex (no "0x" prefix). Newline runs
; the buffer; empty line reprompts.
;
; Commands (one per line):
;   memdump ADDR [LEN] Memory dump (hex), 4 words per row. ("m" is unique.)
;   print ADDR [LEN]   Memory dump (unsigned decimal), 4 words per row.
;   disasm ADDR [LEN]  Disassemble LEN words starting at ADDR. One line per
;                      instruction: ADDR: D A B N (hex). N is suffixed with *
;                      when N is pc+4 (fall-through to next instruction).
;                      Operand labels (regtbl names, or 0xVAL when unlabeled)
;                      appear in parentheses at end of line.
;                      memdump/print/disasm default ADDR to where the previous
;                      dump left off (cont_addr, starts 0) and LEN to 4.
;   :ADDR W1 W2 ...    Load: write the W's to consecutive cells from ADDR.
;   write ADDR VAL     Write a single word.
;   string ADDR text   Store ASCII text (one code per word), 0-terminated.
;   go ADDR            Subroutine-call user code at ADDR. User must `retl`
;                      (or `rets`) to return to the monitor.
;   fill ADDR LEN VAL  Fill the range with VAL.
;   copy SRC DST LEN   Copy LEN words from SRC to DST.
;   test ADDR LEN [VAL] Destructive write+verify; prints "ok" or "FAIL <addr>".
;   sum ADDR LEN       XOR-checksum the range.
;   regs               Dump well-known runtime cells.
;   ? / help           Help.
;   quit               Halt.
;
; Memory map (this program):
;   0x000..0x03F   core.s runtime cells.
;   0x040..0x07F   monitor per-program data.
;   0x080..        monitor code + library subs (image extends past 0x1000;
;                  notably lib/arith.s's pow2_table straddles 0x1000, so do
;                  NOT load user data below 0x4000 -- it would corrupt the
;                  shift/divide table the library depends on).
;   0x4000..       suggested load address for user code (well above the
;                  monitor's footprint, far below the stack region).
;   0x10000..0x10FFF / 0x11000..0x11FFF  dstk / rstk regions (defaults
;                  from lib/stack.s).
;
; Calling convention: `dispatch` does a single `enter` so handlers may call
; library routines freely. Handlers reached by `jmp` must finish with
; `jmp ds_done` (not `rets`). `q` unwinds through `ds_quit` before `halt`.

%include "../lib/core.s"
%include "../lib/stack.s"

; --- per-program data ----------------------------------------------------

.org RAM_BASE + 0x40
cmdch:    .word 0          ; current command character
lit_colon:.word 58          ; ':' (not [0x3a] — address 0x3a is dstk)
parg1:    .word 0          ; parsed argument #1
parg2:    .word 0          ; parsed argument #2
parg3:    .word 0          ; parsed argument #3
parg_cnt: .word 0          ; how many args we parsed
mtmp:     .word 0          ; general scratch (per-command use)
mtmp2:    .word 0
mptr:     .word 0          ; current address during dumps / fills
mend:     .word 0          ; one-past-end during dumps
mval:     .word 0          ; current value (load / fill / sum)
mcol:     .word 0          ; column index within a dump row
go_tgt:   .word 0          ; jump target for `g`
go_ra:    .word 0          ; saved ra around the go-call

cont_addr:.word 0          ; continue address for bare dump/disasm/print
tok_start:.word 0          ; linebuf index of the command token's first char
tok_len:  .word 0          ; length of the command token
cmd_match_h: .word 0       ; handler address of the (unique) matched command
cmd_match_n: .word 0       ; number of command names the token prefixes
cm_i:     .word 0          ; prefix-compare loop index
cm_np:    .word 0          ; current command-name pointer (from cmdtbl)
cm_tp:    .word 0          ; cmdtbl cursor
cm_tc:    .word 0          ; token char during prefix compare
cm_nc:    .word 0          ; name char during prefix compare
cm_pf:    .word 0          ; is_prefix result (1 = token is a prefix of name)
aflag:    .word 0          ; is_alpha result during the token scan

.org RAM_BASE + 0x80

; ========================================================================
;  Top-level loop
; ========================================================================

main:
    set pptr, [banner]
    call puts
prompt_loop:
    set pptr, [prompt_str]
    call puts
    call readline
    bnz lineof, mon_quit
    call dispatch
    jmp prompt_loop
mon_quit:
    halt

; dispatch -- parse the command word from linebuf, match it against cmdtbl by
; shortest unique prefix, and jump to the handler. The non-word commands `:`
; (load) and `?` (help) are special-cased before the alphabetic-token scan.
dispatch:
    enter
    linepos, zero, zero
    call skip_ws
    peek_ch cmdch
    bz cmdch, ds_done                 ; empty line
    beq cmdch, lit_colon, ds_colon    ; ':' load record (no space before addr)
    beq cmdch, ['?'], ds_qmark        ; '?' help

    ; --- scan the alphabetic command token --------------------------------
    mov tok_start, linepos
ds_scan:
    peek_ch mtmp
    is_alpha aflag, mtmp
    bz aflag, ds_scan_done
    inc linepos
    jmp ds_scan
ds_scan_done:
    sub tok_len, linepos, tok_start
    bz tok_len, ds_unknown            ; first char wasn't ':' '?' or a letter

    ; --- match the token against cmdtbl by prefix -------------------------
    cmd_match_n, zero, zero
    set cm_tp, [cmdtbl]
ds_tbl:
    ld cm_np, cm_tp                   ; name pointer (0 terminates the table)
    bz cm_np, ds_tbl_done
    call is_prefix
    inc cm_tp                         ; advance to the handler word
    bz cm_pf, ds_tbl_next
    inc cmd_match_n
    ld cmd_match_h, cm_tp
ds_tbl_next:
    inc cm_tp                         ; advance to the next name word
    jmp ds_tbl
ds_tbl_done:
    bz cmd_match_n, ds_unknown
    bgt cmd_match_n, one, ds_ambig

    ; exactly one match: patch the indirect jump's N field and dispatch.
    st disp_jmp_n_ptr, cmd_match_h
disp_jmp:
    zero, zero, zero, 0               ; N field patched at runtime
disp_jmp_n_ptr: .word disp_jmp+3

ds_unknown:
    set pptr, [unknown_msg]
    call puts
    jmp ds_done
ds_ambig:
    set pptr, [ambig_msg]
    call puts
    jmp ds_done
ds_colon:
    inc linepos                       ; consume the ':'
    jmp do_load
ds_qmark:
    inc linepos                       ; consume the '?'
    jmp do_help

; dispatch epilogue (immediately after dispatch so all handler exits are backward).
ds_done:
    rets
ds_quit:
    pop rstk, ra                      ; unwind dispatch's enter without returning
    jmp mon_quit

; is_prefix -- is the command token (linebuf[tok_start .. tok_start+tok_len))
; a prefix of the null-terminated name string at cm_np? Sets cm_pf to 1/0.
; Leaf-callable; case-sensitive (command names are lowercase).
is_prefix:
    cm_i, zero, zero
ip_loop:
    bge cm_i, tok_len, ip_yes         ; whole token consumed -> it's a prefix
    ; token char = linebuf[tok_start + cm_i]
    add padr, [linebuf], tok_start
    add padr, padr, cm_i
    ip_tld+1, padr, zero
ip_tld:
    cm_tc, 0, zero
    ; name char = mem[cm_np + cm_i]
    add padr, cm_np, cm_i
    ip_nld+1, padr, zero
ip_nld:
    cm_nc, 0, zero
    bz cm_nc, ip_no                   ; name ended before token -> not a prefix
    bne cm_tc, cm_nc, ip_no
    inc cm_i
    jmp ip_loop
ip_yes:
    cm_pf, one, zero
    retl
ip_no:
    cm_pf, zero, zero
    retl

; ========================================================================
;  Argument parsing helpers
; ========================================================================

; parse_args -- skip ws, then parse up to 3 hex words from linebuf into
; parg1/parg2/parg3. Sets parg_cnt to the count (0..3). Stops at EOL or
; on a non-hex byte.
parse_args:
    enter
    parg_cnt, zero, zero
    parg1, zero, zero
    parg2, zero, zero
    parg3, zero, zero

    call skip_ws
    peek_ch mtmp
    bz mtmp, pa_done
    call gethex_word
    bz hxn, pa_done
    mov parg1, hxv
    inc parg_cnt

    call skip_ws
    peek_ch mtmp
    bz mtmp, pa_done
    call gethex_word
    bz hxn, pa_done
    mov parg2, hxv
    inc parg_cnt

    call skip_ws
    peek_ch mtmp
    bz mtmp, pa_done
    call gethex_word
    bz hxn, pa_done
    mov parg3, hxv
    inc parg_cnt
pa_done:
    rets

; mon_range_setup -- after parse_args, set mptr/mend from parg1/parg2.
; Defaults: ADDR=cont_addr (continue from where the last dump left off),
; LEN=4 (one dump row or four instructions). cont_addr starts at 0.
%macro mon_range_setup
    %gensym use_def_addr, have_addr, have_len, def_len
    call parse_args
    bz parg_cnt, use_def_addr
    mov mptr, parg1
    jmp have_addr
use_def_addr:
    mov mptr, cont_addr
have_addr:
    blt parg_cnt, [2], def_len
    mov mtmp, parg2
    jmp have_len
def_len:
    set mtmp, [4]
have_len:
    add mend, mptr, mtmp
%endm

; emit_hex_word -- puthex32 of hxv, then a space.
emit_hex_word:
    enter
    call puthex32
    uart_put space_cell
    rets

; emit_addr -- puthex32 of hxv followed by ": ".
emit_addr:
    enter
    call puthex32
    uart_put colon_cell
    uart_put space_cell
    rets

; emit_dec -- emit mtmp as unsigned decimal (MSB-first), no trailing newline.
; Uses itoa to fill the shared digit buffer, then walks it like putdigs but
; without the terminating LF (so values can sit on one row).
emit_dec:
    enter
    mov pmv, mtmp
    call itoa
    bz lib_digit_cnt, ed_zero
    pidx, lib_digit_cnt, zero
    dec pidx
ed_loop:
    tmp2, lib_digit_base, zero
    add padr, tmp2, pidx
    ed_ld+1, padr, zero
ed_ld:
    pdig, 0, zero
    add pchr, pdig, lib_ascii_0
    uart_put pchr
    bz pidx, ed_done
    dec pidx
    jmp ed_loop
ed_zero:
    uart_put lib_ascii_0
ed_done:
    rets

; ========================================================================
;  m -- memory dump
;
;  Layout: ADDR: W0 W1 W2 W3  ....
;  4 words per line, with a 4-byte ASCII gutter (low byte of each word).
;  Default ADDR=0, LEN=4 words (one row).
; ========================================================================

do_mdump:
    mon_range_setup

md_row:
    bge mptr, mend, md_done
    ; address column
    mov hxv, mptr
    call emit_addr
    ; 4 word columns, remembering them for the gutter
    set mcol, [0]
md_col_loop:
    bge mcol, [4], md_gutter
    bge mptr, mend, md_pad
    ld mtmp, mptr
    mov hxv, mtmp
    call emit_hex_word
    ; cache the word in md_buf[mcol] for the gutter pass
    add padr, [md_buf], mcol
    md_st, padr, zero
md_st:
    0, mtmp, zero
    inc mptr
    inc mcol
    jmp md_col_loop
md_pad:
    ; we ran past mend; emit "         " (8+1 spaces) per missing column
    set pptr, [pad_word]
    call puts
    ; cache 0 in md_buf[mcol] so the gutter is consistent
    add padr, [md_buf], mcol
    md_pst, padr, zero
md_pst:
    0, zero, zero
    inc mcol
    jmp md_col_loop
md_gutter:
    uart_put space_cell
    set mcol, [0]
md_g_loop:
    bge mcol, [4], md_eol
    add padr, [md_buf], mcol
    md_gld+1, padr, zero
md_gld:
    mtmp, 0, zero
    ; low byte
    and mtmp2, mtmp, [0xff]
    blt mtmp2, [0x20], md_g_dot
    bgt mtmp2, [0x7e], md_g_dot
    uart_put mtmp2
    jmp md_g_next
md_g_dot:
    uart_put dot_cell
md_g_next:
    inc mcol
    jmp md_g_loop
md_eol:
    uart_put nl_cell
    jmp md_row
md_done:
    mov cont_addr, mptr               ; bare `dump` continues from here
    jmp ds_done

; Gutter cache + padding before do_load (do not move into .org 0x40).
md_buf:  .fill 4, 0

; ========================================================================
;  print -- decimal memory dump
;
;  Layout: ADDR: V0 V1 V2 V3  (4 unsigned decimal values per row). Mirrors
;  the `dump` layout (hex address column) but values are decimal and there
;  is no ASCII gutter. Default ADDR=cont_addr, LEN=4 words.
; ========================================================================

do_pdump:
    mon_range_setup
pd_row:
    bge mptr, mend, pd_done
    mov hxv, mptr
    call emit_addr
    set mcol, [0]
pd_col:
    bge mcol, [4], pd_eol
    bge mptr, mend, pd_eol
    ld mtmp, mptr
    call emit_dec
    uart_put space_cell
    inc mptr
    inc mcol
    jmp pd_col
pd_eol:
    uart_put nl_cell
    jmp pd_row
pd_done:
    mov cont_addr, mptr               ; bare `print` continues from here
    jmp ds_done

; ========================================================================
;  : -- load record    `:ADDR W1 W2 ...`
;  Single command per line.
; ========================================================================

do_load:
    call parse_args
    blt parg_cnt, one, ds_done
    mov mptr, parg1
    blt parg_cnt, [2], ds_done
    st mptr, parg2
    inc mptr
    blt parg_cnt, [3], dl_more
    st mptr, parg3
    inc mptr
dl_more:
    call skip_ws
    peek_ch mtmp
    bz mtmp, ds_done
    call gethex_word
    bz hxn, ds_done
    st mptr, hxv
    inc mptr
    jmp dl_more

; ========================================================================
;  string -- store ASCII text: `string ADDR text...`
;
;  One character code per word, into consecutive cells from ADDR. A single
;  delimiter run after ADDR is skipped; everything after it (including
;  embedded spaces) is stored verbatim, then a 0 word terminates the run so
;  the result is a usable .strz.
; ========================================================================

do_string:
    call skip_ws
    peek_ch mtmp
    bz mtmp, ds_done                  ; no address given
    call gethex_word
    bz hxn, ds_done
    mov mptr, hxv
    call skip_ws                      ; eat the delimiter before the text
str_loop:
    peek_ch mtmp
    bz mtmp, str_term
    st mptr, mtmp
    inc mptr
    inc linepos
    jmp str_loop
str_term:
    st mptr, zero                     ; null-terminate
    jmp ds_done

; ========================================================================
;  w -- write one word: `w ADDR VAL`
; ========================================================================

do_write:
    call parse_args
    blt parg_cnt, [2], ds_done
    mov mptr, parg1
    st mptr, parg2
    jmp ds_done

; ========================================================================
;  f -- fill: `f ADDR LEN VAL`
; ========================================================================

do_fill:
    call parse_args
    blt parg_cnt, [3], ds_done
    mov mptr, parg1
    add mend, mptr, parg2
df_loop:
    bge mptr, mend, ds_done
    st mptr, parg3
    inc mptr
    jmp df_loop

; ========================================================================
;  c -- copy: `c SRC DST LEN`
; ========================================================================

do_copy:
    call parse_args
    blt parg_cnt, [3], ds_done
    mov mptr, parg1                 ; src
    mov mtmp, parg2                 ; dst
    add mend, mptr, parg3
dc_loop:
    bge mptr, mend, ds_done
    ld mval, mptr
    st mtmp, mval
    inc mptr
    inc mtmp
    jmp dc_loop

; ========================================================================
;  test -- destructive memory test: `test ADDR LEN [VAL]`
;
;  Phase 1 writes each cell: VAL if given, else the cell's own address (an
;  aliasing/stuck-bit test). Phase 2 reads each cell back and compares. On
;  the first mismatch, prints "FAIL <addr>"; otherwise prints "ok".
;  Destroys the contents of the range under test.
; ========================================================================

do_test:
    call parse_args
    blt parg_cnt, [2], ds_done
    mov mptr, parg1
    add mend, mptr, parg2
mt_w:
    bge mptr, mend, mt_v
    blt parg_cnt, [3], mt_w_addr
    st mptr, parg3
    jmp mt_w_next
mt_w_addr:
    st mptr, mptr                     ; write the cell's own address as value
mt_w_next:
    inc mptr
    jmp mt_w
mt_v:
    mov mptr, parg1
mt_v_loop:
    bge mptr, mend, mt_ok
    ld mval, mptr
    blt parg_cnt, [3], mt_exp_addr
    mov mtmp, parg3
    jmp mt_cmp
mt_exp_addr:
    mov mtmp, mptr
mt_cmp:
    bne mval, mtmp, mt_fail
    inc mptr
    jmp mt_v_loop
mt_fail:
    set pptr, [test_fail_msg]
    call puts
    mov hxv, mptr
    call puthex32
    uart_put nl_cell
    jmp ds_done
mt_ok:
    set pptr, [test_ok_msg]
    call puts
    jmp ds_done

; ========================================================================
;  s -- xor-sum checksum: `s ADDR LEN`
; ========================================================================

do_sum:
    call parse_args
    blt parg_cnt, [2], ds_done
    mov mptr, parg1
    add mend, mptr, parg2
    mval, zero, zero
dsm_loop:
    bge mptr, mend, dsm_emit
    ld mtmp, mptr
    xor mval, mval, mtmp
    inc mptr
    jmp dsm_loop
dsm_emit:
    mov hxv, mval
    call puthex32
    uart_put nl_cell
    jmp ds_done

; ========================================================================
;  r -- register / runtime-cell dump
;
;  Walks regtbl, a series of (name_addr, cell_addr) word pairs terminated
;  by (0, 0). For each pair: emit the name, "=", the cell's hex value, LF.
; ========================================================================

do_regs:
    set mptr, [regtbl]
dr_loop:
    ld mtmp, mptr                   ; mtmp = name string address (0 = end)
    bz mtmp, ds_done
    mov pptr, mtmp
    call puts                        ; emits "name="
    inc mptr
    ld mtmp, mptr                   ; mtmp = address of the cell we want to dump
    ld mval, mtmp                   ; mval = mem[mtmp] = the cell's current value
    mov hxv, mval
    call puthex32
    uart_put nl_cell
    inc mptr
    jmp dr_loop

; ========================================================================
;  ? / h -- help
; ========================================================================

do_help:
    set pptr, [help_msg]
    call puts
    jmp ds_done

; ========================================================================
;  g -- go: subroutine-call user code at parg1.
;
;  We patch the N field of a "ra,zero,$+4,?" instruction with parg1, then
;  execute it. The user's code is responsible for returning via retl/rets
;  (i.e. via the conventional ra register). If they halt instead, the
;  simulator stops and we never return.
; ========================================================================

do_go:
    call parse_args
    bz parg_cnt, ds_done
    mov go_tgt, parg1
    ; Patch the N field (offset +3) of go_call with go_tgt.
    st go_call_n_ptr, go_tgt
    ; Save ra (rets will pop the original) and invoke.
    go_ra, ra, zero
go_call:
    ra, zero, $+4, 0              ; N field patched at runtime
    .word 0 - (go_ret)
go_ret:
    ra, go_ra, zero
    jmp ds_done

; Address-of-go_call's-N-field cell, used by the patch.
go_call_n_ptr: .word go_call+3

; ========================================================================
;  d -- disassemble
;
;  Decode 4-word instructions, emitting one line per instruction. Operands
;  are annotated with cell names when they appear in regtbl.
; ========================================================================

di_d:   .word 0
di_a:   .word 0
di_b:   .word 0
di_n:   .word 0
di_pc:  .word 0
di_next: .word 0           ; pc+4
di_tmp: .word 0
di_match: .word 0

do_dasm:
    mon_range_setup

dd_row:
    bge mptr, mend, dd_done
    ; load 4 words
    mov di_pc, mptr
    add di_next, mptr, [4]
    ld di_d, mptr
    inc mptr
    ld di_a, mptr
    inc mptr
    ld di_b, mptr
    inc mptr
    ld di_n, mptr
    inc mptr
    call disasm_instr
    jmp dd_row
dd_done:
    mov cont_addr, mptr               ; bare `disasm` continues from here
    jmp ds_done

; --- disasm_instr: one line for a 4-word instruction at di_pc.
;
;   00009000: 00000006 00000006 00000004 00009004*     (tmp1, tmp1, neg1, 0x00009004)
;
; Operand columns are space + 8 hex digits; N adds * or a pad space when N==pc+4.
; Trailing " (d, a, b, n)" lists regtbl names or 0xVAL for unlabeled operands.

disasm_instr:
    enter
    mov hxv, di_pc
    call emit_addr
    mov hxv, di_d
    call emit_op_col
    mov hxv, di_a
    call emit_op_col
    mov hxv, di_b
    call emit_op_col
    mov hxv, di_n
    call emit_n_col
    call emit_line_trailer
    uart_put nl_cell
    rets

; emit_op_col -- hxv: space + 8 hex digits.
emit_op_col:
    enter
    uart_put space_cell
    call puthex32
    rets

; emit_n_col -- space + 8 hex digits + * or pad space (N column width 10).
emit_n_col:
    enter
    uart_put space_cell
    call puthex32
    beq hxv, di_next, enc_star
    uart_put space_cell
    jmp enc_done
enc_star:
    uart_put asterisk_cell
enc_done:
    rets

; emit_line_trailer -- "     (d, a, b, n)" using regtbl names or 0x hex.
emit_line_trailer:
    enter
    set mcol, [5]
elt_pad:
    uart_put space_cell
    dec mcol
    bnz mcol, elt_pad
    uart_put oparen_cell
    mov hxv, di_d
    call emit_val_label
    mov hxv, di_a
    call emit_trail_sep
    call emit_val_label
    mov hxv, di_b
    call emit_trail_sep
    call emit_val_label
    mov hxv, di_n
    call emit_trail_sep
    call emit_val_label
    uart_put cparen_cell
    rets

emit_trail_sep:
    enter
    set pptr, [comma_sp_str]
    call puts
    rets

; emit_val_label -- regtbl name for hxv, else "0x" + puthex32.
emit_val_label:
    enter
    set mtmp, [regtbl]
evl_loop:
    ld mtmp2, mtmp
    bz mtmp2, evl_hex
    inc mtmp
    ld di_match, mtmp
    inc mtmp
    bne di_match, hxv, evl_loop
    mov pptr, mtmp2
evl_name:
    evl_ld+1, pptr, zero
evl_ld:
    pchr, 0, zero
    bz pchr, evl_done
    beq pchr, ['='], evl_done
    uart_put pchr
    inc pptr
    jmp evl_name
evl_hex:
    uart_put hex0_cell
    uart_put hexx_cell
    call puthex32
evl_done:
    rets

; ========================================================================
;  Strings
; ========================================================================

banner:      .strz "ULQ monitor. ? for help.\n"
prompt_str:  .strz "> "
unknown_msg: .strz "?\n"
ambig_msg:   .strz "? ambiguous\n"
pad_word:    .strz "         "

; Commands may be abbreviated to any unique prefix (e.g. du, di, su, w, g).
help_msg:    .strz "commands (hex args; abbreviate to a unique prefix):\n  memdump ADDR [LEN]   hex memory dump (m)\n  print ADDR [LEN]     decimal memory dump\n  disasm ADDR [LEN]    disassemble\n  :ADDR W...           load words\n  write ADDR VAL       write one word\n  string ADDR text     store ASCII text\n  fill ADDR LEN VAL    fill range with VAL\n  copy SRC DST LEN     copy range\n  test ADDR LEN [VAL]  write+verify range\n  sum ADDR LEN         xor checksum\n  go ADDR              call user code (retl/rets)\n  regs                 dump runtime cells\n  help / ?             this help\n  quit                 halt\n"

test_fail_msg: .strz "FAIL "
test_ok_msg:   .strz "ok\n"

oparen_cell: .word '('
cparen_cell: .word ')'
asterisk_cell: .word '*'
hex0_cell:   .word '0'
hexx_cell:   .word 'x'
comma_sp_str: .strz ", "

; --- command-name table for the dispatcher --------------------------------
;
; Each row: <pointer to lowercase name string>, <handler address>. Terminated
; by <0, 0>. dispatch matches the typed token against these names by shortest
; unique prefix.

cn_memdump: .strz "memdump"
cn_print:  .strz "print"
cn_disasm: .strz "disasm"
cn_write:  .strz "write"
cn_string: .strz "string"
cn_go:     .strz "go"
cn_fill:   .strz "fill"
cn_copy:   .strz "copy"
cn_test:   .strz "test"
cn_sum:    .strz "sum"
cn_regs:   .strz "regs"
cn_help:   .strz "help"
cn_quit:   .strz "quit"

cmdtbl:
    .word cn_memdump, do_mdump
    .word cn_print,  do_pdump
    .word cn_disasm, do_dasm
    .word cn_write,  do_write
    .word cn_string, do_string
    .word cn_go,     do_go
    .word cn_fill,   do_fill
    .word cn_copy,   do_copy
    .word cn_test,   do_test
    .word cn_sum,    do_sum
    .word cn_regs,   do_regs
    .word cn_help,   do_help
    .word cn_quit,   ds_quit
    .word 0, 0

; --- runtime-cell name table for `r` and the disassembler label trailer -----
;
; Each row: <pointer to "name=" string>, <cell address>. Terminated by
; <0, 0>. The trailing '=' on every name lets `do_regs` print "name=hex\n"
; with no extra punctuation; emit_val_label stops at '=' when printing names.

reg_zero: .strz "zero="
reg_neg1: .strz "neg1="
reg_one:  .strz "one="
reg_tmp1: .strz "tmp1="
reg_tmp2: .strz "tmp2="
reg_ra:   .strz "ra="
reg_sp:   .strz "sp="
reg_dstk: .strz "dstk="
reg_rstk: .strz "rstk="
reg_pchr: .strz "pchr="
reg_pptr: .strz "pptr="
reg_hxv:  .strz "hxv="
reg_llen: .strz "linelen="
reg_lpos: .strz "linepos="

regtbl:
    .word reg_zero, zero
    .word reg_neg1, neg1
    .word reg_one,  one
    .word reg_tmp1, tmp1
    .word reg_tmp2, tmp2
    .word reg_ra,   ra
    .word reg_sp,   sp
    .word reg_dstk, dstk
    .word reg_rstk, rstk
    .word reg_pchr, pchr
    .word reg_pptr, pptr
    .word reg_hxv,  hxv
    .word reg_llen, linelen
    .word reg_lpos, linepos
    .word 0, 0

; --- single-char output constants ---------------------------------------

space_cell: .word 0x20
colon_cell: .word ':'
dot_cell:   .word '.'
nl_cell:    .word 10

; ========================================================================
;  Library subroutines (past halt)
; ========================================================================

%include "../lib/subs.s"
