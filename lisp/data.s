; lisp/data.s -- interpreter state, GC bookkeeping, constants, the GC root
; block, and reader/printer scratch. Part of lisp.s (assemble that, not this).

.org 0x40000000 + 0x40

; RAM_BASE constant. Symbol object values are arena *offsets* (physical address
; minus RAM_BASE) so they stay below `fixtag` (0x40000000) and remain
; distinguishable from fixnums; this cell converts between a symbol value and
; the physical arena address it names. See symbols.s / printer.s / primio.s.
ram_base:     .word 0x40000000

; runtime state / GC bookkeeping (raw values -- NOT scanned as roots)
sym_free:     .word SYMARENA      ; next free byte address in SYMARENA (physical)
sym_count:    .word 0             ; number of interned symbols
usr_sym_min:  .word 0             ; first post-init symbol address: operators
                                  ; below this are special forms (set by init)
symlist_base: .word SYMLIST
namebuf_base: .word namebuf

fromspace:    .word SEMISPACE0    ; base of the currently-live semispace
tospace:      .word SEMISPACE1    ; base of the reserve semispace
cons_free:    .word SEMISPACE0    ; bump pointer into the live semispace
heap_end:     .word 0             ; fromspace + SEMISIZE (set by init)
tofence:      .word 0             ; tospace + SEMISIZE (set during a collection)
gc_scan:      .word 0             ; Cheney scan cursor
semisize:     .word SEMISIZE
dstk_top:     .word DSTACK_TOP    ; empty-level data-stack pointer (error reset)
rstk_top:     .word RSTACK_TOP    ; empty-level return-stack pointer (error reset)
fixtag:       .word 0x40000000    ; fixnum tag bit (also 2^30, the wrap modulus)
mask30:       .word 0x3FFFFFFF    ; low 30 bits (fixnum payload mask)
fsign:        .word 0x20000000    ; payload sign bit (bit 29 of a 30-bit fixnum)
roots_lo_c:   .word roots_lo      ; address of first root cell
roots_end_c:  .word roots_end     ; address just past the last root cell

; interned special-form / operator / constant symbols (filled by init_syms).
; These hold symbols (immediates), so the collector need not scan them.
sym_quote:    .word 0
sym_eq:       .word 0
sym_eqvq:     .word 0
sym_car:      .word 0
sym_cdr:      .word 0
sym_cons:     .word 0
sym_cond:     .word 0
sym_if:       .word 0
sym_begin:    .word 0
sym_let:      .word 0
sym_letstar:  .word 0
sym_letrec:   .word 0
sym_setbang:  .word 0
sym_lambda:   .word 0
sym_define:   .word 0
sym_else:     .word 0
sym_true:     .word 0
sym_nil:      .word 0
sym_add:      .word 0
sym_sub:      .word 0
sym_mul:      .word 0
sym_div:      .word 0
sym_mod:      .word 0
sym_remainder:.word 0
sym_numeq:    .word 0
sym_lt:       .word 0
sym_gt:       .word 0
sym_lte:      .word 0
sym_gte:      .word 0
sym_pairq:    .word 0
sym_nullq:    .word 0
sym_listq:    .word 0
sym_not:      .word 0
sym_putc:     .word 0
sym_getc:     .word 0
sym_chars_to_symbol: .word 0
sym_symbol_to_chars: .word 0
sym_peek_char: .word 0
sym_read_char: .word 0
sym_read_line: .word 0
sym_eof_objectq: .word 0
sym_eof:      .word 0
sym_read:     .word 0             ; the user `read` symbol (for the REPL read-switch)
sym_repl:     .word 0             ; the user `repl` symbol (the Lisp read-eval-print loop)
sym_use_lisp_reader: .word 0
sym_apply:    .word 0
sym_write:    .word 0
sym_display:  .word 0
sym_eval:     .word 0
sym_import:   .word 0
sym_guard:    .word 0
sym_fluid:    .word 0
sym_raise:    .word 0
sym_reset:    .word 0
sym_shift:    .word 0
sym_cont:     .word 0
sym_and:      .word 0
sym_or:       .word 0
sym_case:     .word 0
sym_list:     .word 0
sym_setcdrbang:.word 0
sym_zeroq:    .word 0
sym_numberq:  .word 0
sym_integerq: .word 0
sym_exactintegerq:.word 0
sym_quotient: .word 0
sym_modulo:   .word 0
sym_when:     .word 0
sym_unless:   .word 0
sym_arrow:    .word 0
sym_cadr:     .word 0
sym_caddr:    .word 0
sym_cadddr:   .word 0
sym_cddr:     .word 0
sym_caar:     .word 0
sym_cdar:     .word 0
sym_cdddr:    .word 0
%ifeq LISP_DEBUG 1
sym_trace_on: .word 0
sym_trace_off:.word 0
%endif

; --- GC root block: object-holding cells, scanned in place by the collector.
; Every cell here always holds nil or a valid tagged object, never raw scratch.
roots_lo:
genv:   .word 0                   ; global environment (assoc list)
denv:   .word 0                   ; dynamic env: list of binding alists
cenv:   .word 0                   ; current lexical environment for eval
gstk:   .word 0                   ; guard handler stack
dlim:   .word 0                   ; nonzero while inside reset
exn:    .word 0                   ; exception object for guard
gask:   .word 0                   ; guard: handler variable name
gcls:   .word 0                   ; guard: handler clauses list
gbod:   .word 0                   ; guard: body expression list
shift_rv: .word 0                 ; value passed to continuation invoke
shift_k:  .word 0                 ; shift: escape continuation passed to proc
arg1:   .word 0                   ; generic argument / cons inputs
arg2:   .word 0
rv:     .word 0                   ; generic return value
opp:    .word 0                   ; eval: operator
rst:    .word 0                   ; eval: argument expressions
elst:   .word 0                   ; evlis: list cursor
fn:     .word 0                   ; apply: function
argl:   .word 0                   ; apply: evaluated arguments
apold:  .word 0                   ; apply: saved environment
ccls:   .word 0                   ; cond: clause cursor
cclz:   .word 0                   ; cond: matched clause
pks:    .word 0                   ; pairlis: keys
pvs:    .word 0                   ; pairlis: values
pbase:  .word 0                   ; pairlis: base environment
pv1:    .word 0                   ; pairlis: a value
pk2:    .word 0                   ; pairlis: rest of keys
pv2:    .word 0                   ; pairlis: rest of values
ask:    .word 0                   ; assoc: key
asl:    .word 0                   ; assoc: list cursor
aspair: .word 0                   ; assoc: matched pair
ex:     .word 0                   ; expression under evaluation
evbeg_rv: .word 0                   ; evbegin: last evaluated result
case_key: .word 0                   ; case: key being dispatched
case_mode: .word 0                  ; nonzero => cond_find matches case_key + eca_datums
cond_tv:  .word 0                   ; cond: value of a matched test (bodyless clause)
roots_end:

; reader/printer depth limits (raw counters -- NOT in the GC root block)
read_depth:  .word 0
print_depth: .word 0

; apply scratch (non-GC-root)
ap_rest:  .word 0
ap_fix:   .word 0

; --- non-root locals (raw values: counters, addresses, chars, flags) -------
found:  .word 0                   ; assoc / case: hit flag (not a GC object)
dfl:    .word 0                   ; lookup: dynamic frame cursor
k_invoked: .word 0                ; shift: set when k is invoked
%ifeq LISP_DEBUG 1
trace_on: .word 0                 ; nonzero => print each eval entry
dbg_depth:.word 0                 ; scratch for stack-depth printing
%endif

; eval numeric scratch
na:     .word 0
nb:     .word 0
nr:     .word 0
numok:  .word 0
msa:    .word 0                   ; ev_mul: sign of operand A (1 = negative)
msb:    .word 0                   ; ev_mul: sign of operand B

; reader locals
rc:      .word 0
ni:      .word 0
nptr:    .word 0
nameptr: .word 0
srcend:  .word 0
deof:    .word 0
lisp_reader_on: .word 0           ; 1 after (use-lisp-reader): REPL reads via Lisp `read`
nck:     .word 0                  ; number scan/parse cursor
ncnt:    .word 0
nchr:    .word 0
nacc:    .word 0                  ; number accumulator
nsign:   .word 0                  ; reader: 1 if the token has a leading '-'

; printer locals
pox:    .word 0
pocur:  .word 0
pod:    .word 0
pfv:    .word 0                   ; fixnum value being printed
print_left: .word 0               ; remaining print_obj object budget (raw counter)

; intern / streq locals
iidx:     .word 0
slptr:    .word 0
iref:     .word 0
sea:      .word 0
seb:      .word 0
srcp:     .word 0
ich:      .word 0
dstp:     .word 0
car_addr: .word 0
cdr_addr: .word 0
consp:    .word 0
cnw:      .word 0                 ; cons: space-check scratch
pa:       .word 0
pb:       .word 0
ca:       .word 0
cb:       .word 0

; GC scratch (raw)
gp:     .word 0                   ; root/stack/scan pointer
gv:     .word 0                   ; value loaded from a cell
gtmp:   .word 0                   ; flip scratch
fwv:    .word 0                   ; forward: input value
fwr:    .word 0                   ; forward: result value
fwa:    .word 0                   ; forward: old cell address
fwc:    .word 0                   ; forward: old car
fwt:    .word 0                   ; forward: candidate to-space address
fwx:    .word 0                   ; forward: word-address scratch
fwd:    .word 0                   ; forward: old cdr

; eval expression stack (for error backtraces; not GC-scanned)
estk_sp:    .word 0
estk_i:     .word 0
estk_base:  .word estk_storage

namebuf: .fill 128, 0
