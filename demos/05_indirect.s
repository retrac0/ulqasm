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
;   1) Load:  r1 = mem[mem[ptr]]            -- patch A field
;   2) Store: mem[mem[ptr]] = r2            -- patch D field
;
; After halt:
;   r1 (addr 3)       = 0x00C0FFEE   (original target_in value)
;   mem[target_in]    = 0x0000CAFE   (overwritten via indirect store)

%include "lib.s"

main:
    r2, const_sentinel, zero        ; r2 = 0xCAFE

    ; --- LOAD via pointer (2 ULQ instructions) ---
    ; Patch deref_load.A with mem[ptr] (= target_in address)
    deref_load+1, ptr, zero
deref_load:
    r1, 0, zero                     ; A field patched at runtime; r1 = mem[target_in]

    ; --- STORE via pointer (2 ULQ instructions) ---
    ; Patch deref_store.D with mem[ptr]
    deref_store, ptr, zero
deref_store:
    0, r2, zero                     ; D patched at runtime; mem[target_in] = r2

    halt

ptr:            .word target_in     ; pointer -> target_in (resolved at assembly time)
target_in:      .word 0xC0FFEE      ; the cell we deref through ptr
const_sentinel: .word 0xCAFE
