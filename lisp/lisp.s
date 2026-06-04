; lisp.s -- a small Lisp with signed fixnums and a copying garbage collector.
;
; This is the entry point of a modular interpreter. Assemble this file; it pulls
; in the runtime library and the interpreter modules in the right order:
;
;   data.s        interpreter state, GC bookkeeping, constants, the GC root
;                 block, and reader/printer scratch cells   (.org 0x40)
;   types.s       the tag scheme as macros: type predicates + (de)constructors
;   safety.s      bounds checks (heap tags, sym arena, print depth)
;   repl.s        program entry: arm the heap, intern symbols, read/eval/print
;                 loop                                       (.org 0x200)
;   symbols.s     symbol interning (init_syms, intern, streq)
;   gc.s          the allocator (cons) and the stop-and-copy collector
;   primitives.s  cons-cell access (car, cdr, cadr, caddr, eq, atom)
;   evaluator.s   evaluator (%includes macros, env, num, primops, seq, cond,
;                 logic, bind, define, apply, io, engine)
;   reader.s      the recursive-descent reader (refills input on demand)
;   printer.s     the writer (print_obj, put_uint)
;   strings.s     interned-name / error-message string constants
;
; It descends from demos/13_protolisp.s, the purely symbolic predecessor. It
; keeps that McCarthy-style metacircular evaluator and recursive-descent reader
; but adds two things:
;
;   1. A real *fixnum* type (immediate 30-bit signed integers, range
;      -2^29 .. 2^29-1), with the arithmetic / comparison forms
;      + - * / mod = <  .
;   2. A genuine heap: `cons` allocates from one of two semispaces and, when
;      the active half fills, a stop-and-copy (Cheney) collector reclaims the
;      dead cells. The bump-only "grow forever" heap of 13_protolisp is gone.
;
; ----------------------------------------------------------------------------
; The type set (four object kinds, one 32-bit tagged word each):
;
;   nil      = 0                                  test: bz x
;   symbol   = interned name address in SYMARENA  test: x < 0x40000000 (else)
;              (a small positive value; permanent, never moved by the GC)
;   fixnum   = (value & 0x3FFFFFFF) | 0x40000000  test: fixtag <= x < sign_bias
;              (immediate; a 30-bit two's-complement payload; no heap storage.
;               Bit 29 of the payload is the sign: -2^29 .. 2^29-1)
;   cons     = cell_addr | 0x80000000 (sign_bias) test: x >= sign_bias
;              (the 2-word [car,cdr] cell lives in a semispace; the ONLY
;               object kind the collector ever moves)
;
; Booleans are just the symbols t / nil; functions are lambda lists (conses),
; so no extra tags are needed for them. Because equal fixnums are identical
; words, `eq` and `atom` work on fixnums with no special cases. Fixnum
; arithmetic is modulo 2^30 (results are masked to 30 bits and wrap as two's
; complement); `/` truncates toward zero and `mod` takes the sign of the
; dividend. A token like `-5` reads as a negative literal, but a lone `-` is
; the subtraction operator.
;
; ----------------------------------------------------------------------------
; Special forms / primitives understood by `eval`:
;   (quote X)  'X        X, unevaluated
;   (atom X)             t if X is an atom (symbol, fixnum, or nil), else nil
;   (eq X Y)             t if X and Y are the same object, else nil
;   (car X) (cdr X)      list destructuring
;   (cons X Y)           build a pair
;   (cond (T1 E1) ...)   first clause whose test is non-nil
;   (lambda (a ...) B)   a function value (self-evaluating)
;   (define NAME E)      bind NAME globally to the value of E
;   (+ A B) (- A B) (* A B) (/ A B) (mod A B)   fixnum arithmetic
;   (= A B) (< A B)      fixnum comparison -> t / nil
; Bare symbols evaluate to their binding, else to themselves; `t` is pre-bound.
; A `;` starts a comment that runs to the end of the input line.
;
; ----------------------------------------------------------------------------
; Memory map (a 1-megaword address space, 0x00000..0xFFFFF):
;   0x00000..0x0003F  core.s runtime cells
;   0x00040..0x001FF  interpreter cells (incl. the GC root block) + name buffer
;   0x00200..         interpreter code, then library subs
;   0x08000..         SYMLIST  (array of interned symbol addresses)
;   0x09000..         SYMARENA (byte-per-word storage for symbol names)
;   0x40000..0x5FFFF  dstk (data stack, grows down from 0x5FFFF) -- a GC root
;   0x60000..0x7FFFF  rstk (return stack, grows down from 0x7FFFF) -- return
;                     addresses only, so the collector never scans it
;   0x80000..0xBFFFF  semispace 0  (0x40000 words = 131072 two-word cells)
;   0xC0000..0xFFFFF  semispace 1  (likewise)
;
; The collector flips between the two semispaces. At any one time only one is
; live, so the usable heap is 131072 cells, but dead cells are reclaimed, so a
; long-running session that produces garbage never exhausts memory.
;
; ----------------------------------------------------------------------------
; Garbage collection (stop-and-copy, Cheney's iterative algorithm):
;
; `cons` is the sole allocator and the sole place a collection can begin. It is
; only ever reached from contexts where every live object is reachable from the
; ROOT SET, which is exactly:
;   (a) the contiguous block of object-holding cells [roots_lo, roots_end), and
;   (b) the live region of the data stack [dstk+1, DSTACK_TOP].
; Every value pushed on dstk by this interpreter is a Lisp object, and the
; return stack holds only return addresses, so scanning those two regions finds
; every root.
;
; A collection: flip from/to space; forward every root cell in place; then
; Cheney-scan the freshly copied cells in to-space, forwarding each car and cdr,
; until the scan pointer catches the allocation pointer. `forward` copies a cons
; the first time it is seen (leaving a forwarding pointer -- a "broken heart" --
; in the old car slot) and returns the existing copy on later visits; immediates
; (nil / symbol / fixnum) pass through untouched.
;
; ----------------------------------------------------------------------------
; Calling conventions and invariants (read this before adding a routine):
;
;   * "Registers" are fixed global cells, not a frame. The shared ones are
;     arg1 / arg2 (inputs), rv (result), and the per-phase cells named by
;     prefix (ev* eval, as* assoc, pl*/p* pairlis, ...). A callee may clobber
;     any cell it is documented to use, so a caller must copy anything it still
;     needs out of those cells (or onto dstk) before calling.
;
;   * Leaf vs non-leaf. A routine that calls NOTHING ends with `retl` and may
;     assume `ra` still holds its return address. A routine that calls anything
;     must bracket itself with `enter` / `rets` (which save/restore `ra` on the
;     return stack). Using `retl` after a nested call corrupts the return path.
;
;   * GC-safety (the load-bearing rule). `cons` may move every cons cell. So a
;     value that must survive a `cons` (or anything that can reach `cons`:
;     eval, evlis, pairlis, apply, the reader, ...) must be reachable from the
;     root set during the call -- i.e. held in a cell inside [roots_lo,
;     roots_end) (data.s) OR spilled onto dstk and reloaded afterward. Cells
;     outside the root block (e.g. `ex`, numeric scratch) must NOT hold a live
;     object across such a call. When adding an object-holding cell, put it in
;     the root block; when adding an allocator caller, spill live values first.
;
;   * Type tests and (de)constructors go through the macros in types.s
;     (bcons / bncons / bfixc / bnfix / tag_fixnum / tag_cons / untag_cons), so
;     the tag scheme lives in one place.
;
;   * Runtime errors funnel through `raise` (repl.s): it prints a message and
;     unwinds non-locally to the REPL top, resetting BOTH stacks to empty.
;     A handler reports an error with `set pptr, [str_...]` then `jmp raise`
;     (never `call` -- raise does not return). Because the unwind clears the
;     data stack, it also clears the abandoned computation's GC roots.
;
; ----------------------------------------------------------------------------

; Enlarge the data/return stacks well past lib/stack.s's 4 KW defaults: the
; metacircular evaluator recurses deeply, and a too-small return stack will
; silently grow into the data stack and corrupt it. lib/stack.s guards its
; defaults with `%ifndef DSTACK_TOP`, so defining them here (before the include)
; makes our larger values win.
%ifndef LISP_DEBUG
%define LISP_DEBUG 0
%endif
%ifndef LISP_SAFE
%define LISP_SAFE 0
%endif
; All memory regions are RAM-relative (RAM_BASE = 0x40000000). Spelled as
; absolute literals because %define substitution does not re-expand a define's
; body. See the memory map in the lisp.s header / ISA.md.
%define DSTACK_TOP 0x4013FFFF       ; dstk top (0x120000..0x13FFFF, 128 KW)
%define RSTACK_TOP 0x4015FFFF       ; rstk top (0x140000..0x15FFFF, 128 KW)
%define DSTACK_LO  0x40120000
%define RSTACK_LO  0x40140000
%define STACK_CHECK 1
%define NAMEBUF_MAX 127
%define ESTK_MAX 1024
%define LINEBUF_SIZE 256
%define LINEBUF_LIMIT 255
; Upper bound on the number of objects `print_obj` will emit for one datum.
; Cyclic (e.g. a set-cdr! self-loop, or a closure that captures its global
; environment) or pathologically large structures terminate with a trailing
; "..." rather than looping forever / overflowing the print recursion.
%define PRINT_BUDGET 8192
%define SYMLIST_MAX 0x1000
%define SYMARENA_END 0x401A0000       ; arena ends where the heap begins
%define READ_DEPTH_MAX 512
%define PRINT_DEPTH_MAX 512
%define FIXNUM_MAX 0x1FFFFFFF
%define FIXNUM_MAX_DIV10 0x03333333
%define FIXNUM_MAX_DIV16 0x0FFFFFFF

%include "../lib/core.s"
%include "../lib/stack.s"

%define SYMLIST    0x40160000        ; interned-symbol address array (8 KW)
%define SYMARENA   0x40162000        ; symbol name storage (~248 KW)
%define SEMISPACE0 0x401A0000        ; heap semispace 0 (SEMISIZE words)
%define SEMISPACE1 0x402D0000        ; heap semispace 1
%define SEMISIZE   0x130000          ; ~1.19 MW per semispace (SEMISPACE1+SEMISIZE = RAM ceiling)

%include "data.s"
%include "types.s"
%include "safety.s"
%include "debug.s"
%include "repl.s"
%include "symbols.s"
%include "gc.s"
%include "primitives.s"
%include "evaluator.s"
%include "reader.s"
%include "printer.s"
%include "strings.s"

%include "../lib/subs.s"

; Eval-stack (1024 words) after all code; image must stay below SYMLIST (0x8000).
estk_storage: .fill 1024, 0

; --- Layout guard ----------------------------------------------------------
; See test/Main.hs "layout guard" (arWords < SYMLIST).
