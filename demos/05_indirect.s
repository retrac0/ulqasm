; 05_indirect.s -- pointer dereference and indirect store via self-modification
;
; ULQ has no register-indirect addressing -- every operand is a fixed memory
; address baked into the instruction word. To read or write through a pointer,
; we patch the relevant field of a "trampoline" instruction at runtime, then
; execute it.
;
; Setup:
;   ptr        -- pointer cell; its content is the address of target_in
;   target_in  -- the cell we read from and write to
;
; Sequence:
;   1) Load:  loaded = mem[mem[ptr]]
;   2) Store: mem[mem[ptr]] = stored
;
; After halt:
;   loaded            = 0x00C0FFEE
;   mem[target_in]    = 0x0000CAFE

%include "../lib/core.s"

main:
    stored, const_sentinel, zero

    deref_load+1, ptr, zero
deref_load:
    loaded, 0, zero

    deref_store, ptr, zero
deref_store:
    0, stored, zero

    halt

loaded:         .word 0
stored:         .word 0
ptr:            .word target_in
target_in:      .word 0xC0FFEE
const_sentinel: .word 0xCAFE
