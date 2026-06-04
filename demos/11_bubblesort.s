; 11_bubblesort.s -- in-place bubble sort on a small array.
;
; Sorts a 5-element array [5, 3, 8, 1, 9] in ascending order and prints the
; array before and after sorting, one element per line.
;
; Demonstrates pointer arithmetic via the `ld` / `st` macros (see
; demos/05_indirect.s and ISA.md §5): to read or write arr[k], compute the
; address arr+k into a scratch cell, then use `ld` / `st` to dereference.
;
; Words:
;   print_array   non-leaf; loops i=0..4, indirect-loads each element, prints
;   sort          leaf; standard bubble sort with outer changed-flag loop
;
; Example:  sim 11_bubblesort.bin
;           5 3 8 1 9   (before)
;           1 3 5 8 9   (after)

%include "../lib/core.s"
%include "../lib/stack.s"

; --- per-program data -------------------------------------------------------

.org RAM_BASE + 0x40
arr:     .word 5, 3, 8, 1, 9   ; 5 elements at arr+0 .. arr+4

i:       .word 0                ; index for print_array
j:       .word 0                ; index for sort inner loop
changed: .word 0
val_a:   .word 0
val_b:   .word 0
idx:     .word 0                ; scratch: arr_base + index
idx2:    .word 0                ; scratch: arr_base + index + 1

.org RAM_BASE + 0x80

; --- top level --------------------------------------------------------------

main:
    call print_array
    call sort
    call print_array
    halt

; --- print_array: ( -- )  print each element on its own line ---------------
; Non-leaf: uses `print` which calls itoa/puts and clobbers ra.

print_array:
    enter
    i, zero, zero
pa_loop:
    bge i, [5], pa_done
    add idx, [arr], i
    ld val_a, idx
    print val_a
    inc i
    jmp pa_loop
pa_done:
    rets

; --- sort: ( -- )  bubble sort in-place ------------------------------------
; Leaf: no calls to mul/print, so ra is never clobbered.

sort:
s_outer:
    changed, zero, zero         ; changed = 0
    j, zero, zero               ; j = 0
s_inner:
    bge j, [4], s_inner_done    ; j >= N-1: end pass

    add idx, [arr], j
    ld val_a, idx               ; val_a = arr[j]

    mov idx2, idx
    inc idx2
    ld val_b, idx2              ; val_b = arr[j+1]

    ble val_a, val_b, s_no_swap

    ; swap: arr[j] = val_b, arr[j+1] = val_a
    st idx, val_b
    st idx2, val_a
    changed, one, zero          ; mark that a swap occurred

s_no_swap:
    inc j
    jmp s_inner
s_inner_done:
    bne changed, zero, s_outer  ; repeat if any swap happened this pass
    retl

%include "../lib/subs.s"
