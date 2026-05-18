; 12_monitor.s -- interactive machine-language monitor for ULQ.
;
; A KIM-1/Apple-II-style monitor that runs under the simulator. Reads a line
; from UART, parses a single-character command, dispatches. All operands are
; hex (no "0x" prefix). Newline runs the buffer; empty line reprompts.
;
; Commands (one per line):
;   m ADDR [LEN]       Memory dump, 4 words per row. Defaults: ADDR=0, LEN=4.
;   d ADDR [LEN]       Disassemble LEN words starting at ADDR. One tabular
;                      line per instruction: ADDR: D A B N (hex, annotated).
;                      N is always shown; prefix * when N is pc+4. Defaults:
;                      ADDR=0, LEN=4.
;   :ADDR W1 W2 ...    Load: write the W's to consecutive cells from ADDR.
;   w ADDR VAL         Write a single word.
;   g ADDR             Subroutine-call user code at ADDR. User must `retl`
;                      (or `rets`) to return to the monitor.
;   f ADDR LEN VAL     Fill the range with VAL.
;   c SRC DST LEN      Copy LEN words from SRC to DST.
;   s ADDR LEN         XOR-checksum the range.
;   r                  Dump well-known runtime cells.
;   ? / h              Help.
;   q                  Halt.
;
; Memory map (this program):
;   0x000..0x03F   core.s runtime cells.
;   0x040..0x07F   monitor per-program data.
;   0x080..        monitor code + library subs.
;   0x1000..       suggested load address for user code (well above the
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

.org 0x40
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

.org 0x80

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

; dispatch -- read the first non-ws character of linebuf; jump to handler.
dispatch:
    enter
    linepos, zero, zero
    call skip_ws
    peek_ch cmdch
    bz cmdch, ds_done                 ; empty line
    inc linepos                       ; consume the command char once, here
    beq cmdch, ['m'], do_mdump
    beq cmdch, ['d'], do_dasm
    beq cmdch, lit_colon, do_load
    beq cmdch, ['w'], do_write
    beq cmdch, ['g'], do_go
    beq cmdch, ['f'], do_fill
    beq cmdch, ['c'], do_copy
    beq cmdch, ['s'], do_sum
    beq cmdch, ['r'], do_regs
    beq cmdch, ['?'], do_help
    beq cmdch, ['h'], do_help
    beq cmdch, ['q'], ds_quit
    set pptr, [unknown_msg]
    call puts
    jmp ds_done

; dispatch epilogue (immediately after dispatch so all handler exits are backward).
ds_done:
    rets
ds_quit:
    pop rstk, ra                      ; unwind dispatch's enter without returning
    jmp mon_quit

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
; Defaults: ADDR=0, LEN=4 (one dump row or four instructions).
%macro mon_range_setup
    %gensym use_def_addr, have_addr, have_len, def_len
    call parse_args
    bz parg_cnt, use_def_addr
    mov mptr, parg1
    jmp have_addr
use_def_addr:
    mptr, zero, zero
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
    jmp ds_done

; Gutter cache + padding before do_load (do not move into .org 0x40).
md_buf:  .fill 4, 0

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
    jmp ds_done

; --- disasm_instr: tabular line for one 4-word instruction at di_pc.
;
;   00009000:  00000006 (tmp1)   00000006 (tmp1)   00000004 (neg1)  *00009004
;
; Each operand column is 21 characters: leading space, 8 hex digits, then a
; 12-character annotation field (" (name    )" or blanks). Column N uses *
; instead of a leading space when N is the fall-through target (pc+4).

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
    uart_put nl_cell
    rets

; emit_op_col -- hxv: 21-char column (space + hex + 12-char annotation).
emit_op_col:
    enter
    uart_put space_cell
    call puthex32
    call emit_annot12
    rets

; emit_n_col -- like emit_op_col, but leading * when hxv == di_next.
emit_n_col:
    enter
    beq hxv, di_next, enc_star
    uart_put space_cell
    jmp enc_hex
enc_star:
    uart_put asterisk_cell
enc_hex:
    call puthex32
    call emit_annot12
    rets

; emit_annot12 -- 12-char field: " (name    )" if hxv is a regtbl cell
; address, else twelve spaces. hxv preserved on entry; clobbered inside.
emit_annot12:
    set mtmp, [regtbl]
ea_loop:
    ld mtmp2, mtmp
    bz mtmp2, ea_blank
    inc mtmp
    ld di_match, mtmp
    inc mtmp
    bne di_match, hxv, ea_loop
    uart_put space_cell
    uart_put oparen_cell
    mov pptr, mtmp2
    mcol, zero, zero
ea_name:
    ea_ld+1, pptr, zero
ea_ld:
    pchr, 0, zero
    bz pchr, ea_pad
    beq pchr, ['='], ea_pad
    uart_put pchr
    inc mcol
    inc pptr
    bge mcol, [8], ea_close
    jmp ea_name
ea_pad:
    bge mcol, [8], ea_close
    uart_put space_cell
    inc mcol
    jmp ea_pad
ea_close:
    uart_put cparen_cell
    jmp ea_done
ea_blank:
    set mcol, [12]
ea_sp:
    uart_put space_cell
    dec mcol
    bnz mcol, ea_sp
ea_done:
    retl

; ========================================================================
;  Strings
; ========================================================================

banner:      .strz "ULQ monitor. ? for help.\n"
prompt_str:  .strz "> "
unknown_msg: .strz "?\n"
pad_word:    .strz "         "
help_msg:    .strz "commands: m d : w g f c s r ? h q (hex args; see source)\n"

oparen_cell: .word '('
cparen_cell: .word ')'
asterisk_cell: .word '*'

; --- runtime-cell name table for `r` and the disassembler annotator -----
;
; Each row: <pointer to "name=" string>, <cell address>. Terminated by
; <0, 0>. The trailing '=' on every name lets `do_regs` print "name=hex\n"
; with no extra punctuation; emit_annot12 stops at '=' when annotating.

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
