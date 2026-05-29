; lisp/types.s -- the tag scheme in one place: predicates and (de)constructors
; for the four object kinds. Macros only, no storage. Include after data.s (so
; fixtag / mask30 / fsign exist) and before any module that touches objects.
;
; One 32-bit tagged word per object (see the lisp.s header for the full story):
;
;   nil      x == 0
;   symbol   0 < x < fixtag             interned name address; never moves
;   fixnum   fixtag <= x < sign_bias    30-bit signed payload in the low bits
;   cons     x >= sign_bias             cell address | sign_bias; the only
;                                        kind the collector relocates
;
; Adding a new object kind should mean editing THIS file (a predicate + a
; constructor), plus forward (gc.s), print_obj (printer.s), and the reader --
; not hunting raw `bge x, sign_bias` tests scattered across the interpreter.
;
; NOTE: sign_bias doubles as the "high bit set" boundary for raw signed
; integers (e.g. the magnitude/sign juggling in ev_mul). Those are arithmetic
; tests on untagged values, not type tests, so they intentionally do NOT use
; these macros.

; --- predicates (branch on type) -------------------------------------------

; bcons rX, tgt -- branch to tgt if rX is a cons cell.
%macro bcons rX, tgt
    bge rX, sign_bias, tgt
%endm

; bncons rX, tgt -- branch to tgt if rX is NOT a cons (i.e. an immediate:
; nil, symbol, or fixnum).
%macro bncons rX, tgt
    blt rX, sign_bias, tgt
%endm

; bfixc rX, tgt -- branch to tgt if rX is a fixnum, ASSUMING rX is already
; known not to be a cons. One branch, so it stays cheap on the hot path; use
; only after a preceding cons test has ruled cons out.
%macro bfixc rX, tgt
    bge rX, fixtag, tgt
%endm

; bnfix rX, tgt -- branch to tgt if rX is NOT a fixnum (full range check, safe
; standalone).
%macro bnfix rX, tgt
    blt rX, fixtag, tgt
    bge rX, sign_bias, tgt
%endm

; --- (de)constructors ------------------------------------------------------

; tag_fixnum rD, rVal -- rD = the fixnum wrapping raw integer rVal. Masks rVal
; to the 30-bit payload IN PLACE (rVal is clobbered) and applies the tag.
%macro tag_fixnum rD, rVal
    and rVal, rVal, mask30
    add rD, rVal, fixtag
%endm

; tag_cons rD, rAddr -- rD = tagged cons pointer for the cell at word addr rAddr.
%macro tag_cons rD, rAddr
    add rD, rAddr, sign_bias
%endm

; untag_cons rD, rPtr -- rD = the car-slot word address of cons pointer rPtr
; (the cdr slot is the next word).
%macro untag_cons rD, rPtr
    sub rD, rPtr, sign_bias
%endm
