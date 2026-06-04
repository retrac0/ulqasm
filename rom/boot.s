; boot.s -- ROM boot stub for the ROM/RAM/IO machine.
;
; Memory map (word addresses):
;   ROM 0x00000000..0x000FFFFF  (1 MW, read-only)  -- this stub + payload image
;   RAM 0x40000000..0x403FFFFF  (4 MW)
;   IO  0x80000000..            -- 16550-like UART at 0x80001000
;
; On reset pc=0, so the CPU starts here in ROM. This stub copies the payload
; image (which the build wrapper appended at ROM word PAYLOAD_SRC) into RAM at
; RAM_BASE, then jumps to RAM_BASE. The payload is assembled to run at RAM_BASE
; (its first word is the usual `zero: .word 0,0,0,main` trampoline), so the jump
; lands on that trampoline and control passes to the payload's `main`.
;
; Self-modification problem: the ULQ machine has no register-indirect addressing,
; so a copy loop must patch an instruction's operand fields at runtime. ROM is
; read-only and cannot be patched, so the one self-modified instruction -- the
; "trampoline" that performs each word move -- lives in RAM. The loop body in ROM
; patches the trampoline's D (dest) and A (src) fields, then jumps to it; the
; trampoline performs the move and jumps back into ROM.
;
; PAYLOAD_LEN (payload word count) is supplied by the build wrapper via
; -DPAYLOAD_LEN=<n>. RAM is zeroed at reset, so the scratch `bzero` cell reads 0
; for free and is used as the immediate-zero source by the bset/bjmp macros.

%define RAM_BASE    0x40000000
%define PAYLOAD_SRC 0x1000              ; ROM word offset where the payload image begins
                                        ; (wrapper pads this stub to PAYLOAD_SRC words)

%ifndef PAYLOAD_LEN
%define PAYLOAD_LEN 0x8000              ; default for standalone assembly / tests
%endif

; --- RAM scratch (high in RAM, far above any payload; dead once we jump) ------
; SCRATCH base = RAM_BASE + 0x3F0000 = 0x403F0000. (%define substitution is
; single-pass, so these are spelled as literals rather than SCRATCH+n.)
%define bzero 0x403F0000                ; always 0 (RAM is zeroed at reset)
%define bone  0x403F0001                ; 1
%define bneg1 0x403F0002                ; 0xFFFFFFFF (-1)
%define btmp  0x403F0003                ; branch scratch (value unused)
%define src   0x403F0004                ; current ROM source address
%define dst   0x403F0005                ; current RAM dest address
%define cnt   0x403F0006                ; remaining word count
%define tramp 0x403F0008                ; RAM trampoline: tramp..tramp+3 move,
                                        ;                 tramp+4..+7 jump back to ROM

; --- minimal boot macros (do NOT use lib/core.s: its RAM cells are not yet set).
; Each is a single ULQ instruction. bset/binc/bdec are 3-field (N defaults to
; $+4), so they fall through to the next instruction whether or not the implicit
; branch fires; only bzero is read as B, never written, so it stays 0.

%macro bset rD, rS                      ; rD = mem[rS]   (copy through scratch zero)
    rD, rS, bzero
%endm

%macro binc rD                          ; rD = rD + 1
    rD, rD, bneg1
%endm

%macro bdec rD                          ; rD = rD - 1
    rD, rD, bone
%endm

%macro bjmp tgt                         ; unconditional jump
    bzero, bzero, bzero, tgt
%endm

.org 0
boot_entry: .word 0, 0, 0, boot_main    ; reset vector: branch to boot_main

; --- ROM constants (read-only data, copied into RAM scratch at startup) -------
c_one:     .word 1
c_neg1:    .word 0xFFFFFFFF
c_src:     .word PAYLOAD_SRC
c_rambase: .word RAM_BASE
c_paylen:  .word PAYLOAD_LEN
c_bzero:   .word bzero                   ; address of the RAM zero cell
c_tramp4:  .word tramp+4                  ; address of the trampoline's return jump
c_cont:    .word boot_cont               ; address of the ROM loop continuation

boot_main:
    ; Initialise RAM scratch constants from ROM (bzero is already 0).
    bset bone,  c_one
    bset bneg1, c_neg1
    bset src,   c_src
    bset dst,   c_rambase
    bset cnt,   c_paylen
    ; Build the RAM trampoline's fixed fields:
    ;   tramp+0 (D) and tramp+1 (A) are patched per word in the loop.
    ;   tramp+2 (B) = address of bzero  -> move computes mem[A]-0.
    ;   tramp+3 (N) = tramp+4           -> a taken branch also lands on the
    ;                                      return jump (fall-through is +4 too).
    bset tramp+2, c_bzero
    bset tramp+3, c_tramp4
    ; tramp+4..+7: an unconditional jump back to boot_cont in ROM.
    bset tramp+4, c_bzero               ; D = bzero
    bset tramp+5, c_bzero               ; A = bzero
    bset tramp+6, c_bzero               ; B = bzero
    bset tramp+7, c_cont                ; N = boot_cont
    bjmp boot_loop

boot_loop:
    ; while cnt >= 1: copy one word; else fall through to the payload jump.
    btmp, bone, cnt, boot_copy          ; branch to boot_copy if 1 <= cnt
    bjmp RAM_BASE                        ; done: enter the payload trampoline

boot_copy:
    bset tramp+0, dst                   ; patch trampoline D = current dest value
    bset tramp+1, src                   ; patch trampoline A = current src value
    bjmp tramp                          ; run the move in RAM; it returns to boot_cont

boot_cont:
    binc src
    binc dst
    bdec cnt
    bjmp boot_loop
