; getc -- blocking read of one byte from UART in into pchr; return via ra.

getc:
    pchr, UART_IN, zero
    getc0+3, ra, zero, getc0
getc0:
    zero, zero, zero, 0
