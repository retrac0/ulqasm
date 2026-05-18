; bench_loop.s -- one-instruction spin loop for simulator throughput tests.
;
; Each cycle executes a single OISC step: mem[0] = mem[0] - mem[0], then branches
; back to address 0. No MMIO, no library code.

.org 0
bench_loop:
    0, 0, 0, bench_loop
