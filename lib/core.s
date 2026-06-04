; core.s -- ULQ runtime: boot trampoline, runtime cells, instruction macros.
;
; ULQ instruction layout (4 words): [D, A, B, N]
;     mem[D] = mem[A] - mem[B]    (32-bit unsigned subtraction)
;     branch to N when mem[A] <= mem[B]   (zero result OR borrow)
;     else pc += 4
;
; Conventions assumed by the demos and library (all relative to RAM_BASE, the
; base of RAM on the ROM/RAM/IO machine -- see the memory map in ISA.md):
;     RAM_BASE+0x00..0x3F   runtime cells (scratch, sp, library helpers)
;     RAM_BASE+0x40..0x7F   per-program data (each demo defines its own cells)
;     RAM_BASE+0x80..       code (universal; per-program and library routines)
;     RAM_BASE+0x100000..   leaf data stack (sp), STC stacks, then (for Lisp)
;                           symbol table and heap -- see the per-program maps.
;
; The program is assembled to run at RAM_BASE. On the real machine the ROM boot
; stub (rom/boot.s) copies this image into RAM and jumps to RAM_BASE, where the
; `zero: .word 0,0,0,main` trampoline below branches to `main`.
;
; Macro style: strict three-address `op dst, a, b` for binary ops,
;              two-address `op dst, src` for unary ops,
;              `bxx a, b, tgt` for branches.
; Exception:  `inc D` / `dec D` stay 1-argument (in-place) -- the 2-arg
;             form would double their cost from 1 to 2 ULQ instructions.

%define RAM_BASE 0x40000000

; --- Memory-mapped IO (the IO page at 0x80000000) ---
; 16550-like UART at 0x80001000. THR (transmit) and RBR (receive) share the
; data register at offset 0; LSR is at offset 5. The simulator keeps THRE/TEMT
; (transmit-empty) always set, so a direct THR write is always accepted, and a
; RBR read blocks until a byte arrives, returning 0 at EOF -- matching the
; library's existing "write to send, read to receive, 0 == EOF" contract.
%define UART     0x80001000        ; THR: write low byte to transmit
%define UART_IN  0x80001000        ; RBR: read receives the next byte (0 at EOF)
%define UART_LSR 0x80001005        ; line status: bit0 DR (rx ready), bit5 THRE
%define LSR_DR   0x01
%define LSR_THRE 0x20
%define HALT     0x80000000        ; write D=HALT to terminate

; --- Runtime data: boot trampoline at RAM_BASE, then runtime cells ---
;
; Execution enters at RAM_BASE (via the ROM boot stub). The first 4 words are
; the `zero` cell and a boot instruction [D=0, A=0, B=0, N=main]; mem[zero] reads
; 0 and the instruction unconditionally branches to `main`. Demos define `main`.

.org RAM_BASE
zero:   .word 0, 0, 0, main
neg1:   .word 0xFFFFFFFF
one:    .word 1
tmp1:   .word 0
tmp2:   .word 0
ra:     .word 0
sp:     .word RAM_BASE + 0x11FFFF    ; leaf data stack top (region 0x100000..0x11FFFF, grows down)
lib_ascii_0:    .word '0'
lib_ascii_space:.word 32
lib_ascii_lf:   .word 10
lib_const_10:   .word 10
lib_digit_cnt:  .word 0
lib_digit0:     .fill 12, 0
lib_digit_base: .word lib_digit0
lma:    .word 0
lmb:    .word 0
lmi:    .word 0
lmp:    .word 0
pmv:    .word 0
pdig:   .word 0
pidx:   .word 0
pchr:   .word 0
padr:   .word 0

; 0x25, 0x26 are claimed by lib/stack.s (dstk, rstk) when included.
; lib/stack.s also claims 0x38..0x3A (stk_t0..stk_t2) from the reserved
; future-scratch region below.
; Skip 0x25/0x26 here so stack.s's .org lands at the expected place.
.org RAM_BASE + 0x27
sign_bias: .word 0x80000000     ; for signed-compare / signed-branch bias trick
tmps:      .word 0              ; scratch for multi-instr inline macros
                                ; (kept separate from tmp1/tmp2, which several
                                ; arithmetic macros use internally)

; --- bitwise routine scratch (see lib/bits.s) ---
lba:    .word 0                 ; bitwise input A
lbb:    .word 0                 ; bitwise input B
lbr:    .word 0                 ; bitwise result
lbc:    .word 0                 ; bitwise shift count
lbm:    .word 0                 ; (unused; reserved)
lbt:    .word 0                 ; scratch: current bit value

; --- division routine scratch (see lib/arith.s) ---
lda:    .word 0                 ; dividend
ldb:    .word 0                 ; divisor
ldq:    .word 0                 ; quotient
ldr:    .word 0                 ; remainder
ldi:    .word 0                 ; loop index

; --- private cells for arith.s and bits.s subroutines ---
idsa:   .word 0                 ; sign of dividend (idivmod)
idsb:   .word 0                 ; sign of divisor (idivmod)
idra:   .word 0                 ; saved ra (idivmod)
lsra:   .word 0                 ; saved ra (lshr / lsar)

; 0x38..0x3A claimed by lib/stack.s (stk_t0..stk_t2) when included.
; 0x3B..0x3F reserved for future routine scratch.

; --- code section -----------------------------------------------------------
.org RAM_BASE + 0x80

; ===========================================================================
; Section 1: Single-instruction primitives (1 ULQ instr each)
; ===========================================================================

%macro nop
    zero, zero, zero
%endm

%macro halt
    HALT, zero, zero, 0
%endm

%macro jmp tgt
    zero, zero, zero, tgt
%endm

; --- arithmetic (1 instr) ---

%macro neg rD, rX
    rD, zero, rX
%endm

%macro sub rD, rA, rB
    rD, rA, rB
%endm

; 1-arg, in-place (intentional exception to three-address rule).
%macro inc rD
    rD, rD, neg1
%endm

%macro dec rD
    rD, rD, one
%endm

; --- bitwise (1 instr) ---

; not dst, src -- `dst = ~src = 0xFFFFFFFF - src = neg1 - src`.
%macro not rD, rX
    rD, neg1, rX
%endm

; --- immediate / load constant (1 instr) ---

; set dst, val -- name for the existing `dst, val, zero` idiom.
; Works with named cells (set x, neg1) and with litpool refs (set x, [42]).
%macro set rD, rV
    rD, rV, zero
%endm

; --- I/O (1 instr) ---

%macro uart_put r
    UART, r, zero
%endm

%macro uart_get r
    r, UART_IN, zero
%endm

; ===========================================================================
; Section 2: Two-instruction primitives
; ===========================================================================

%macro mov rD, rS
    tmp1, zero, rS
    rD, zero, tmp1
%endm

%macro add rD, rA, rB
    tmp1, zero, rB
    rD, rA, tmp1
%endm

; shl1 dst, src -- `dst = src << 1 = src + src`. Alias for the common case.
%macro shl1 rD, rX
    tmp1, zero, rX
    rD, rX, tmp1
%endm

; --- indirect memory (2 instr) ---
;
; ULQ has no register-indirect addressing; the trick is to patch the next
; instruction's operand field with the pointer value at runtime, then
; execute it. See ISA.md §5 for the underlying mechanism.

; ld dst, ptr -- `dst = mem[mem[ptr]]`
%macro ld dst, ptr
    %gensym site
    site+1, ptr, zero
site:
    dst, 0, zero
%endm

; st ptr, src -- `mem[mem[ptr]] = mem[src]`
%macro st ptr, src
    %gensym site
    site, ptr, zero
site:
    0, src, zero
%endm

; ===========================================================================
; Section 3: Branches (3-arg: `bxx a, b, tgt`)
; ===========================================================================

; --- unsigned ---

%macro ble rA, rB, tgt
    tmp1, rA, rB, tgt
%endm

%macro bge rA, rB, tgt
    tmp1, rB, rA, tgt
%endm

%macro bgt rA, rB, tgt
    tmp1, rA, rB, $+8
    zero, zero, zero, tgt
%endm

%macro blt rA, rB, tgt
    tmp1, rA, rB, $+8
    zero, zero, zero, $+12
    tmp1, rB, rA, $+8
    zero, zero, zero, tgt
%endm

%macro beq rA, rB, tgt
    tmp1, rA, rB, $+8
    zero, zero, zero, $+8
    tmp1, rB, rA, tgt
%endm

%macro bne rA, rB, tgt
    tmp1, rA, rB, $+8
    zero, zero, zero, tgt
    tmp1, rB, rA, $+8
    zero, zero, zero, tgt
%endm

; --- test-against-zero shortcuts ---

%macro bz rX, tgt
    tmp1, rX, zero, tgt
%endm

%macro bnz rX, tgt
    tmp1, rX, zero, $+8
    zero, zero, zero, tgt
%endm

; --- signed (sign-bias trick: bias both by 0x80000000 so signed order
;             matches unsigned order, then use the unsigned branch) ---
;
; Note: the unsigned branch macros use tmp1; we use tmps so the bias-setup
; adds don't fight the branch's internal scratch.

%macro bles rA, rB, tgt
    tmp1, zero, sign_bias
    tmps, rA, tmp1
    tmp1, zero, sign_bias
    tmp2, rB, tmp1
    ble tmps, tmp2, tgt
%endm

%macro bges rA, rB, tgt
    tmp1, zero, sign_bias
    tmps, rA, tmp1
    tmp1, zero, sign_bias
    tmp2, rB, tmp1
    bge tmps, tmp2, tgt
%endm

%macro bgts rA, rB, tgt
    tmp1, zero, sign_bias
    tmps, rA, tmp1
    tmp1, zero, sign_bias
    tmp2, rB, tmp1
    bgt tmps, tmp2, tgt
%endm

%macro blts rA, rB, tgt
    tmp1, zero, sign_bias
    tmps, rA, tmp1
    tmp1, zero, sign_bias
    tmp2, rB, tmp1
    blt tmps, tmp2, tgt
%endm

; ===========================================================================
; Section 4: Derived arithmetic (inline)
; ===========================================================================

; abs dst, src -- `dst = |src|` treating src as signed.
%macro abs rD, rX
    %gensym neg_lbl, done
    bge rX, sign_bias, neg_lbl
    mov rD, rX
    jmp done
neg_lbl:
    rD, zero, rX
done:
%endm

; eq dst, a, b -- `dst = (a == b) ? 1 : 0`.
%macro eq rD, rA, rB
    %gensym yes, done
    beq rA, rB, yes
    rD, zero, zero
    jmp done
yes:
    rD, one, zero
done:
%endm

; neq dst, a, b -- `dst = (a != b) ? 1 : 0`.
%macro neq rD, rA, rB
    %gensym yes, done
    bne rA, rB, yes
    rD, zero, zero
    jmp done
yes:
    rD, one, zero
done:
%endm

; cmpu dst, a, b -- unsigned compare: dst = -1 if a<b, 0 if a==b, +1 if a>b.
%macro cmpu rD, rA, rB
    %gensym le_lbl, done, eq_lbl
    ble rA, rB, le_lbl
    rD, one, zero           ; a > b
    jmp done
le_lbl:
    beq rA, rB, eq_lbl
    rD, neg1, zero          ; a < b
    jmp done
eq_lbl:
    rD, zero, zero          ; a == b
done:
%endm

; cmps dst, a, b -- signed compare: dst = -1 if a<b, 0 if a==b, +1 if a>b.
%macro cmps rD, rA, rB
    %gensym le_lbl, done, eq_lbl
    bles rA, rB, le_lbl
    rD, one, zero
    jmp done
le_lbl:
    beq rA, rB, eq_lbl
    rD, neg1, zero
    jmp done
eq_lbl:
    rD, zero, zero
done:
%endm

; ===========================================================================
; Section 5: Subroutine call / return
; ===========================================================================
;
; Stack operations (push/pop/peek) and the STC return-stack discipline
; (enter/rets) live in lib/stack.s. Only the calling primitives -- which
; are fundamental to the machine abstraction -- live here.
;
; call: single-instruction leaf call. The data word holds 0 - retaddr so the
; subtraction `mem[ra] = mem[zero] - mem[data] = retaddr` produces the return
; address, and the branch fires because the negated-address has its high bit
; set. See ISA.md §7 for the underlying trick.
;
; retl: leaf-word return. Self-modify the next instruction's N field with
; ra, then execute it. "retl" = "return from leaf" -- the suffix marks that
; ra must still hold the return address (no nested calls have clobbered it).
; Non-leaf words use `rets` (defined in stack.s) which pops ra off the return
; stack first.

%macro call target
    %gensym ret
    ra, zero, $+4, target
    .word 0 - (ret)
ret:
%endm

%macro retl
    %gensym ret_jmp
    ret_jmp+3, ra, zero, ret_jmp
ret_jmp:
    zero, zero, zero, 0
%endm

; ===========================================================================
; Section 6: Wrappers around library subroutines
; ===========================================================================
;
; Each wrapper loads the routine's input cells, performs a `call`, then
; reads the result. The underlying routines live in lib/arith.s and
; lib/bits.s -- pulled in by lib/subs.s after the program's halt.

%macro mul dst, a, b
    %gensym ret
    mov lma, a
    mov lmb, b
    ra, zero, $+4, lmul
    .word 0 - (ret)
ret:
    mov dst, lma
%endm

; --- division (unsigned: udivmod in lib/arith.s) ---

%macro divmod dq, dr, a, b
    %gensym ret
    mov lda, a
    mov ldb, b
    ra, zero, $+4, udivmod
    .word 0 - (ret)
ret:
    mov dq, ldq
    mov dr, ldr
%endm

%macro div dst, a, b
    %gensym ret
    mov lda, a
    mov ldb, b
    ra, zero, $+4, udivmod
    .word 0 - (ret)
ret:
    mov dst, ldq
%endm

%macro mod dst, a, b
    %gensym ret
    mov lda, a
    mov ldb, b
    ra, zero, $+4, udivmod
    .word 0 - (ret)
ret:
    mov dst, ldr
%endm

; --- division (signed: idivmod in lib/arith.s) ---

%macro idivmod dq, dr, a, b
    %gensym ret
    mov lda, a
    mov ldb, b
    ra, zero, $+4, idivmod
    .word 0 - (ret)
ret:
    mov dq, ldq
    mov dr, ldr
%endm

%macro idiv dst, a, b
    %gensym ret
    mov lda, a
    mov ldb, b
    ra, zero, $+4, idivmod
    .word 0 - (ret)
ret:
    mov dst, ldq
%endm

%macro imod dst, a, b
    %gensym ret
    mov lda, a
    mov ldb, b
    ra, zero, $+4, idivmod
    .word 0 - (ret)
ret:
    mov dst, ldr
%endm

; --- min / max (inline, no library subroutine) ---

%macro min rD, rA, rB
    %gensym a_smaller, done
    ble rA, rB, a_smaller
    mov rD, rB
    jmp done
a_smaller:
    mov rD, rA
done:
%endm

%macro max rD, rA, rB
    %gensym a_bigger, done
    bge rA, rB, a_bigger
    mov rD, rB
    jmp done
a_bigger:
    mov rD, rA
done:
%endm

; --- bitwise (routines in lib/bits.s) ---

%macro and dst, a, b
    %gensym ret
    mov lba, a
    mov lbb, b
    ra, zero, $+4, lband
    .word 0 - (ret)
ret:
    mov dst, lbr
%endm

%macro or dst, a, b
    %gensym ret
    mov lba, a
    mov lbb, b
    ra, zero, $+4, lbor
    .word 0 - (ret)
ret:
    mov dst, lbr
%endm

%macro xor dst, a, b
    %gensym ret
    mov lba, a
    mov lbb, b
    ra, zero, $+4, lbxor
    .word 0 - (ret)
ret:
    mov dst, lbr
%endm

; --- shifts (routines in lib/bits.s) ---

%macro shl dst, src, count
    %gensym ret
    mov lba, src
    mov lbc, count
    ra, zero, $+4, lshl
    .word 0 - (ret)
ret:
    mov dst, lba
%endm

%macro shr dst, src, count
    %gensym ret
    mov lba, src
    mov lbc, count
    ra, zero, $+4, lshr
    .word 0 - (ret)
ret:
    mov dst, lba
%endm

%macro sar dst, src, count
    %gensym ret
    mov lba, src
    mov lbc, count
    ra, zero, $+4, lsar
    .word 0 - (ret)
ret:
    mov dst, lba
%endm

%macro print val
    %gensym ret1, ret
    mov pmv, val
    ra, zero, $+4, itoa
    .word 0 - (ret1)
ret1:
    ra, zero, $+4, putdigs
    .word 0 - (ret)
ret:
%endm
