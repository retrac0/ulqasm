; 11_bubblesort.s -- in-place bubble sort on a small array.
;
; Sorts a 5-element array [5, 3, 8, 1, 9] in ascending order and prints the
; array before and after sorting, one element per line.
;
; Demonstrates pointer arithmetic via the self-modifying indirect load/store
; idiom (see demos/05_indirect.s): to read or write arr[k], compute the
; address arr+k into a scratch cell, then patch the A or D field of a
; trampoline instruction before executing it.
;
; Words:
;   print_array   non-leaf; loops i=0..4, indirect-loads each element, prints
;   sort          leaf; standard bubble sort with outer changed-flag loop
;
; Example:  sim 11_bubblesort.bin
;           5 3 8 1 9   (before)
;           1 3 5 8 9   (after)

%include "../lib/core.s"
%include "../lib/stc.s"

; --- per-program data -------------------------------------------------------

.org 0x38
arr:     .word 5, 3, 8, 1, 9   ; 5 elements at arr+0 .. arr+4

i:       .word 0                ; index for print_array
j:       .word 0                ; index for sort inner loop
changed: .word 0
val_a:   .word 0
val_b:   .word 0
idx:     .word 0                ; scratch: arr_base + index
idx2:    .word 0                ; scratch: arr_base + index + 1

.org 0x80

; --- top level --------------------------------------------------------------

main:
    call print_array
    call sort
    call print_array
    halt

; --- print_array: ( -- )  print each element on its own line ---------------
; Non-leaf: uses `print` which calls itoa/puts and clobbers ra.

print_array:
    wenter
    i, zero, zero
pa_loop:
    bge i, [5], pa_done
    ; indirect load: val_a = arr[i]
    add idx, [arr], i
    pa_ld+1, idx, zero
pa_ld:
    val_a, 0, zero
    print val_a
    inc i
    jmp pa_loop
pa_done:
    wexit

; --- sort: ( -- )  bubble sort in-place ------------------------------------
; Leaf: no calls to mul/print, so ra is never clobbered.

sort:
s_outer:
    changed, zero, zero         ; changed = 0
    j, zero, zero               ; j = 0
s_inner:
    bge j, [4], s_inner_done    ; j >= N-1: end pass

    ; indirect load: val_a = arr[j]
    add idx, [arr], j
    s_ld_a+1, idx, zero
s_ld_a:
    val_a, 0, zero

    ; indirect load: val_b = arr[j+1]
    mov idx2, idx
    inc idx2
    s_ld_b+1, idx2, zero
s_ld_b:
    val_b, 0, zero

    ; if val_a <= val_b: no swap needed
    ble val_a, val_b, s_no_swap

    ; swap: arr[j] = val_b, arr[j+1] = val_a
    s_st_a, idx, zero
s_st_a:
    0, val_b, zero
    s_st_b, idx2, zero
s_st_b:
    0, val_a, zero
    changed, one, zero          ; mark that a swap occurred

s_no_swap:
    inc j
    jmp s_inner
s_inner_done:
    bne changed, zero, s_outer  ; repeat if any swap happened this pass
    leaf_return

%include "../lib/subs.s"
