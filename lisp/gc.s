; lisp/gc.s -- the allocator and stop-and-copy collector. Part of lisp.s.
; ===========================================================================
; Allocation (cons) and the garbage collector
; ===========================================================================

; cons: rv = new pair with car=arg1, cdr=arg2. Triggers a collection (which may
; move arg1/arg2 -- both are roots, so they are forwarded) if the live
; semispace cannot hold another cell. Non-leaf: it may call gc.
cons:
    enter
    mov cnw, cons_free
    inc cnw
    inc cnw                        ; cnw = cons_free + 2
    ble cnw, heap_end, cons_do
    call gc
    mov cnw, cons_free
    inc cnw
    inc cnw
    ble cnw, heap_end, cons_do
    set pptr, [str_oom]
    call puts
    halt
cons_do:
    mov consp, cons_free
    st consp, arg1
    inc consp
    st consp, arg2
    add rv, cons_free, sign_bias   ; tag (high bit set)
    inc cons_free
    inc cons_free
    rets

; forward: in fwv (a tagged object), out fwr (its location after this GC).
; Immediates are returned unchanged; a cons is copied to to-space the first
; time it is seen and a forwarding pointer is left behind. Leaf.
forward:
    blt fwv, sign_bias, fw_imm     ; nil / symbol / fixnum: not moved
    sub fwa, fwv, sign_bias        ; fwa = car-slot address of the old cell
    ld fwc, fwa                    ; fwc = old car
    blt fwc, sign_bias, fw_copy    ; car not a cons -> cell not yet forwarded
    sub fwt, fwc, sign_bias
    blt fwt, tospace, fw_copy      ; car points outside to-space -> not a marker
    bge fwt, tofence, fw_copy
    fwr, fwc, zero                 ; already forwarded: car IS the new pointer
    retl
fw_copy:
    add fwr, cons_free, sign_bias  ; new tagged pointer
    st cons_free, fwc              ; mem[free]   = old car
    sub fwx, fwa, neg1             ; fwx = old cdr address (fwa + 1)
    ld fwd, fwx
    sub fwx, cons_free, neg1       ; fwx = new cdr address (free + 1)
    st fwx, fwd                    ; mem[free+1] = old cdr
    st fwa, fwr                    ; install forwarding marker in old car slot
    inc cons_free
    inc cons_free
    retl
fw_imm:
    fwr, fwv, zero
    retl

; gc: a full stop-and-copy collection. Non-leaf. On entry the live data is in
; `fromspace`; we copy everything reachable into `tospace`, then swap the two so
; future allocation continues in the space we just filled.
gc:
    enter
    ; aim the allocation / scan pointers at the (empty) to-space
    mov cons_free, tospace
    mov gc_scan, tospace
    add tofence, tospace, semisize
    ; forward the root cells [roots_lo, roots_end)
    mov gp, roots_lo_c
gc_rloop:
    bge gp, roots_end_c, gc_rdone
    ld gv, gp
    mov fwv, gv
    call forward
    st gp, fwr
    inc gp
    jmp gc_rloop
gc_rdone:
    ; forward the live data-stack slots [dstk+1, DSTACK_TOP]
    mov gp, dstk
    inc gp
gc_sloop:
    bgt gp, dstk_top, gc_sdone
    ld gv, gp
    mov fwv, gv
    call forward
    st gp, fwr
    inc gp
    jmp gc_sloop
gc_sdone:
    ; Cheney scan: forward car and cdr of each copied cell
gc_cloop:
    bge gc_scan, cons_free, gc_cdone
    ld gv, gc_scan
    mov fwv, gv
    call forward
    st gc_scan, fwr
    inc gc_scan
    ld gv, gc_scan
    mov fwv, gv
    call forward
    st gc_scan, fwr
    inc gc_scan
    jmp gc_cloop
gc_cdone:
    ; swap roles: the space we just filled becomes the live space
    mov gtmp, fromspace
    mov fromspace, tospace
    mov tospace, gtmp
    mov heap_end, tofence
    rets
