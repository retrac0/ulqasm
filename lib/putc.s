; putc -- write mem[pchr] to UART out and return via ra.

putc:
    UART, pchr, zero
    putc0+3, ra, zero, putc0
putc0:
    zero, zero, zero, 0
