# ULQ ISA Programming Manual

A guide to writing code on the ULQ one-instruction machine. Where [MANUAL.md](MANUAL.md)
documents the assembler and toolchain, this document is concerned with the *machine* — how
its single instruction is shaped, what idioms grow out of that shape, and how to compose
those idioms into something readable.

The running theme is that ULQ has no built-in registers, no addressing modes, no immediate
operands, no opcodes other than the one, and **no register-indirect addressing**. Every
construct in this manual — arithmetic, control flow, pointers, the stack, function calls,
Forth-style threaded code — is reduced to combinations of one primitive: subtract two memory
cells and conditionally branch.

---

## Table of Contents

1. [The ULQ Instruction](#1-the-ulq-instruction)
2. [Runtime Cells and Conventions](#2-runtime-cells-and-conventions)
3. [Building Blocks](#3-building-blocks)
4. [Branches](#4-branches)
5. [The Indirection Problem](#5-the-indirection-problem)
6. [The Stack](#6-the-stack)
7. [Function Calls](#7-function-calls)
8. [Synthesised Arithmetic](#8-synthesised-arithmetic)
9. [I/O and Halting](#9-io-and-halting)
10. [Composing Larger Programs](#10-composing-larger-programs)
11. [Stack-Oriented Code: Subroutine-Threaded Forth](#11-stack-oriented-code-subroutine-threaded-forth)
12. [Worked Example](#12-worked-example)
13. [Quick Reference](#13-quick-reference)

---

## 1. The ULQ Instruction

ULQ has exactly one instruction. It occupies four consecutive 32-bit words:

```
[ D, A, B, N ]
```

Each field is an absolute memory address fixed at assembly time. The four addresses name,
respectively, a destination, two source operands, and a branch target.

**Effect of one cycle:**

```
mem[D] ← (mem[A] − mem[B])  mod 2³²
if mem[A] ≤ mem[B]:            (unsigned compare)
    pc ← N
else:
    pc ← pc + 4
```

Three facts to internalise immediately:

- The write to `mem[D]` happens **every cycle**, whether the branch is taken or not.
- The branch fires when the subtraction would have **borrowed or produced zero** — that is,
  when `mem[A] ≤ mem[B]` as unsigned 32-bit values. Equality counts as a taken branch.
- Subtraction wraps modulo 2³². So `0 − k` for `k > 0` produces a large positive value with
  the high bit set; we use this constantly to fake negative immediates.

There are no addressing modes, no immediate operands, no condition flags retained between
instructions, and no opcodes beyond the one. Every "instruction" in the rest of this manual
is built by *choosing the addresses* in one or more `[D, A, B, N]` words.

---

## 2. Runtime Cells and Conventions

Because the instruction has no immediate operands, common constants must live in memory and
be referenced by address. The standard library [lib/core.s](lib/core.s) reserves the bottom
of memory for a small set of fixed cells:

| Name | Value | Purpose |
|------|-------|---------|
| `zero` | 0 | Pseudo-immediate 0. Used everywhere — as a source, as a dummy destination, as a "do nothing useful" target. The first four words of memory are the boot trampoline (see below); `zero` labels the first of them. |
| `neg1` | 0xFFFFFFFF | Pseudo-immediate −1. The `inc` macro computes `D − (−1) = D + 1`. |
| `one` | 1 | Pseudo-immediate 1. The `dec` macro computes `D − 1`. |
| `tmp1` | 0 | Scratch destination — for instructions whose write side is uninteresting. |
| `tmp2` | 0 | Second scratch (so two writes can coexist without aliasing). |
| `ra` | 0 | Return-address register. Convention: every call leaves the return address here. |
| `sp` | 0x7FF | Data stack pointer. Stack grows downward through page 4. |

The exact addresses come from `lib/core.s` placing these cells contiguously from address 0;
they aren't important to the programmer and aren't part of the ABI — refer to the cells by
name and let the assembler resolve them.

Several more cells (`lib_const_10`, `lma`, `lmb`, the digit buffer, …) belong to library
routines and are documented in [lib/core.s](lib/core.s) lines 30–45.

**The boot trampoline.** The simulator begins execution at pc=0. Address 0 is also the
`zero` cell. The first four words of memory are written:

```asm
.org 0
zero:   .word 0, 0, 0, main
```

…which is simultaneously the cell named `zero` *and* the instruction `[0, 0, 0, main]`.
That instruction executes as: load `mem[0] = 0` and `mem[0] = 0`, write `0 − 0 = 0` to
`mem[0]` (harmless — it was already 0), then branch to `main` because `0 ≤ 0`. One
instruction; no other setup needed.

**Memory map.** The convention used by the demos (and reinforced by `.org` directives in
core.s):

| Range | Use |
|-------|-----|
| `0x00..0x3F` | Runtime cells (zero, neg1, one, tmp1, tmp2, ra, sp, library helpers; reserved for core.s + stack.s) |
| `0x40..0x7F` | Per-program data |
| `0x80..` | Code (program code, then library routines included via lib/subs.s) |
| `0x400..0x7FF` | Leaf-level data stack (`sp` from core.s, starts at 0x7FF, grows down) |
| `0x10000..0x10FFF` | STC data stack (`dstk` from stack.s, top 0x10FFF, grows down) |
| `0x11000..0x11FFF` | STC return stack (`rstk` from stack.s, top 0x11FFF, grows down) |

---

## 3. Building Blocks

The simplest operations — set, copy, negate, add, increment — are one or two ULQ
instructions. Each entry below shows the macro from [lib/core.s](lib/core.s), the underlying
words, and the reasoning.

### Zero a cell — 1 instruction

```asm
zero D:    D, zero, zero
```

`mem[zero] − mem[zero] = 0`. The branch fires (`0 ≤ 0`) but lands on the very next
instruction anyway, since the `N` field defaults to `pc + 4` when omitted.

### Negate — 1 instruction

```asm
neg D, X:  D, zero, X
```

`mem[D] ← 0 − mem[X]`. Single primitive: two's-complement negation falls out of the
instruction shape.

### Move — 2 instructions

```asm
mov D, S:  tmp1, zero, S
           D,    zero, tmp1
```

Negate `S` into `tmp1`, then negate `tmp1` into `D`. The double-negate cancels out, but
you can't fuse it into one ULQ instruction because every instruction must subtract two
*existing* cells. There is no "copy" primitive; copy is two negations.

### Subtract and add — 1 and 2 instructions

```asm
sub D, A, B:    D, A, B                    ; the raw instruction

add D, A, B:    tmp1, zero, B              ; tmp1 = -B
                D,    A,    tmp1           ; D = A - (-B) = A + B
```

### Increment and decrement — 1 instruction each

```asm
inc D:    D, D, neg1     ; D = D - (-1)
dec D:    D, D, one      ; D = D - 1
```

These are why the `neg1` and `one` cells exist.

### Unconditional jump — 1 instruction

```asm
jmp tgt:  zero, zero, zero, tgt
```

`0 ≤ 0` is always true, so the branch always fires. The write to `zero` is harmless
because it stores 0 over a cell that already holds 0.

### No-op — 1 instruction

```asm
nop:   zero, zero, zero
```

Same shape with `N` defaulted to `pc + 4`: branch taken to the next instruction, which is
the same place the fall-through would go.

### Halt — 1 instruction

```asm
halt:  HALT, zero, zero, 0      ; HALT = 0xFFFFFFFF
```

The simulator special-cases `D = 0xFFFFFFFF` and stops *before* executing the write. The
branch target `0` is never reached.

---

## 4. Branches

The raw ULQ branch is "branch if less-or-equal (unsigned)". Every other comparison is
built by chaining one or two `ble`s with `$+N` relative skips.

```asm
ble A, B, tgt:    tmp1, A, B, tgt          ; branch if A ≤ B
bge A, B, tgt:    tmp1, B, A, tgt          ; swap operands
```

Strict inequalities cost an extra instruction because the raw instruction can't express
strict less-than directly:

```asm
bgt A, B, tgt:    tmp1, A, B, $+8          ; skip the jmp if A ≤ B
                  zero, zero, zero, tgt    ; otherwise A > B; jump
```

```asm
blt A, B, tgt:    tmp1, A, B, $+8          ; skip-jmp if A ≤ B (don't yet branch)
                  zero, zero, zero, $+12   ; else: fall through, equality untested
                  tmp1, B, A, $+8          ; reach here only if A > B; skip
                  zero, zero, zero, tgt    ; reach here iff A < B
```

Equality and inequality combine two `ble`s in the two directions:

```asm
beq A, B, tgt:    tmp1, A, B, $+8          ; if A ≤ B continue, else skip the next
                  zero, zero, zero, $+8    ; (skip) — A > B, definitely not equal
                  tmp1, B, A, tgt          ; A ≤ B AND B ≤ A ⇒ A = B

bne A, B, tgt:    tmp1, A, B, $+8          ; if A ≤ B continue, else jump
                  zero, zero, zero, tgt    ; A > B, certainly ≠
                  tmp1, B, A, $+8          ; reach here only if A ≤ B; if B ≤ A skip
                  zero, zero, zero, tgt    ; A < B
```

**The general pattern.** Any predicate `P(A,B)` decomposes into one or two `ble` tests
glued with `$+N` skips. The skip distances are multiples of 4 (one ULQ instruction is
4 words). Reading branch chains becomes a matter of asking, for each `$+N`: "what cell
are we landing on, and what is its predicate?"

---

## 5. The Indirection Problem

> ULQ has no register-indirect addressing. Every operand is an absolute address fixed in
> the instruction word at assembly time. To read or write through a pointer there is
> exactly one technique: **patch the trampoline instruction at runtime, then execute it.**

This is the conceptual centre of the ISA. Almost every higher-level construct — the stack,
function calls, array indexing, vtables, anything that touches a pointer — reduces to this
trick.

### Indirect load — 2 instructions

```asm
;   dst = mem[mem[ptr]]
    load+1, ptr, zero       ; write mem[ptr] into the A field of `load`
load:
    dst, 0, zero            ; the 0 is the placeholder we just overwrote
```

`load+1` is the address of `load`'s A field (each instruction is four words; `load+0` is D,
`load+1` is A, `load+2` is B, `load+3` is N). The first instruction copies `mem[ptr]` into
that field. When `load` then executes, its A field names the cell pointed to by `ptr`, so
the load reads through the pointer.

### Indirect store — 2 instructions

```asm
;   mem[mem[ptr]] = src
    store, ptr, zero        ; write mem[ptr] into the D field of `store`
store:
    0, src, zero            ; the 0 is the placeholder
```

Same idea, targeting the D field instead of A.

### Why this works

Instructions live in writable memory. The cells that hold the operands of an instruction
are reachable by ordinary subtraction-and-store. We aim a normal store at one of those
operand cells, and the next instruction reads the patched value when the CPU fetches it.

Both demos and the standard library use this pattern under the surface for everything that
needs pointer semantics. Once you internalise it, the stack and the call/return mechanism
in §6 and §7 follow immediately.

A pure example, with no library, lives in [demos/05_indirect.s](demos/05_indirect.s).

---

## 6. The Stack

A stack on ULQ is just memory plus a pointer cell `sp`. Since `sp` lives in memory, every
push and pop is an indirect store or load — which means every push and pop uses the
trampoline trick from §5.

### Convention

`sp` points at the **next free slot**. Push writes to `mem[sp]` then decrements. Pop
increments then reads from `mem[sp]`. The stack grows toward lower addresses.

### push — 3 instructions

```asm
push stk, val:
    $+4, stk, zero          ; patch D field of next instr with mem[stk]
    0,   val, zero          ; mem[mem[stk]] = mem[val] - 0 = mem[val]
    dec stk                 ; (one ULQ instruction)
```

(`stk` here is the *name* of the stack pointer cell, e.g. `sp` or `rsp`. The macro is
parameterised so multiple independent stacks can coexist.)

### pop — 3 instructions

```asm
pop stk, dest:
    inc stk                 ; sp now points at the top live element
    $+5, stk, zero          ; patch A field of next instr with mem[stk]
    dest, 0, zero           ; mem[dest] = mem[mem[stk]] - 0
```

The `$+5` (not `$+4`) is because we want the A field of the *load* instruction, which is
offset 1 within that instruction, and the patch target is the next instruction starting
at `$+4`. The A field of that next instruction is therefore at `$+5`.

### peek — 4 instructions

```asm
peek stk, dest:
    inc stk
    $+5, stk, zero
    dest, 0, zero
    dec stk                 ; restore sp
```

A live demonstration of all three lives in [demos/06_stack.s](demos/06_stack.s).

### Multiple stacks

There is nothing special about `sp`. A second stack pointer (say, `rsp`) gives you a second
independent stack. The [stack.s](lib/stack.s) layer in §11 uses exactly this technique: `sp`
is the data stack, `rsp` is the return stack, and both use the same `push`/`pop` macros.

---

## 7. Function Calls

The ULQ instruction always writes (the subtraction) and conditionally branches. A function
call must do exactly those two things: jump to the callee, and stash the return address
somewhere. The instruction can do both in one cycle — we just need the subtraction to
produce the return address.

### The negative-return-address trick — 1-instruction call

At assembly time, precompute the negation of the return address:

```asm
call_neg: .word 0 - (callsite + 4)
```

The call site is then a single ULQ instruction:

```asm
callsite:
    ra, zero, call_neg, FUNC
```

What happens at runtime:
- `mem[ra] ← mem[zero] − mem[call_neg] = 0 − (−(callsite + 4)) = callsite + 4`
- The branch tests `mem[zero] ≤ mem[call_neg]`. Since `call_neg`'s high bit is set (it's
  the two's-complement of a positive address), its unsigned value is enormous and `0` is
  much less. The branch fires and we jump to `FUNC`.

After this single instruction, `ra` holds the return address and pc is at `FUNC`. One
cycle. No stack manipulation, no separate "save link" step.

The pattern is so common that [stack.s](lib/stack.s) wraps it in a macro:

```asm
%macro call target
    %gensym ret
    ra, zero, $+4, target   ; ra ← 0 − mem[$+4] = ret
    .word 0 - (ret)         ; ← the negative-return-address constant
ret:
%endm
```

The `%gensym ret` makes a unique label so the macro is safe to invoke many times.

### Return — 2 instructions

The callee must jump through `ra` — but ULQ's branch target `N` is an absolute address
baked into the instruction. We patch it at runtime:

```asm
    ret_jmp+3, ra, zero, ret_jmp   ; copy mem[ra] into N field of ret_jmp
ret_jmp:
    zero, zero, zero, 0            ; jmp to the patched target
```

`ret_jmp+3` names the N field (offset 3 within the 4-word instruction). The first
instruction copies the return address there. The second instruction is an unconditional
jump whose target was just rewritten.

A full leaf-call demo with both halves is [demos/04_leafcall.s](demos/04_leafcall.s).

### Nested calls

`ra` is a single global cell. If function `f` calls function `g`, then `g`'s call writes
the new return address over `f`'s saved `ra`. To call from inside a function, save `ra`
first:

```asm
    tmp1, ra, zero               ; save the outer return address
    call inner                   ; call inner (writes ra ← callsite+4)
    ra, tmp1, zero               ; restore — ra now points back to f's caller
```

`lib/puts.s` does this around every `putc` call. For deeper nesting, push `ra` onto a
return stack instead — which is what `enter`/`rets` in [stack.s](lib/stack.s) do.

---

## 8. Synthesised Arithmetic

ULQ has no multiplier, no divider, and no bitwise operators. Everything beyond
subtraction is a software loop.

### Multiply — repeated addition

The `lmul` routine in [lib/arith.s](lib/arith.s) computes `lma ← lma × lmb` by adding `lma` to a running product
`lmb` times:

```asm
lmul:
    mov lmi, lma
    lmp, zero, zero
lmul_loop:
    beq lmb, zero, lmul_done
    add lmp, lmp, lmi
    dec lmb
    jmp lmul_loop
lmul_done:
    mov lma, lmp
    ...
```

`O(N)` in the multiplier. For larger products this could be replaced with a shift-and-add
loop, but no shift operation exists either; you would have to extract bits with subtract-
and-compare. For the demos this naive version is adequate.

### Division — repeated subtraction

[lib/itoa.s](lib/itoa.s) extracts decimal digits by subtracting 10 until the dividend is
below 10, counting subtractions:

```asm
itoa_mod:
    bge pmv, lib_const_10, itoa_sub
    jmp itoa_store
itoa_sub:
    sub pmv, pmv, lib_const_10
    inc pdig
    jmp itoa_mod
```

The remainder is what `pmv` decays to, the quotient is the counter `pdig`. Same shape
works for any divisor.

### Multiply by a small constant — `add` chains

You can multiply by powers of 2 by adding a cell to itself:

```asm
add x, x, x         ; x = 2x
add x, x, x         ; x = 4x
add x, x, x         ; x = 8x
```

Combine with one extra add for the leftover bit. [lib/itoa.s](lib/itoa.s) needs to index
into a 12-word digit array, so it computes `5 × index` with three adds:

```asm
add padr, pidx, pidx    ; 2*pidx
add padr, padr, padr    ; 4*pidx
add padr, padr, pidx    ; 5*pidx
```

The art of producing small constants efficiently this way is the same art used in
constant-multiplication peephole passes in conventional compilers.

### Bitwise operations

Implemented in [lib/bits.s](lib/bits.s) via a 32-iteration bit loop driven by a
precomputed `pow2_table` of bit-values (defined in [lib/arith.s](lib/arith.s),
shared with `udivmod`). Three caller-facing macros, all 3-address:

```asm
and  dst, a, b      ; bitwise AND
or   dst, a, b      ; bitwise OR
xor  dst, a, b      ; bitwise XOR
```

`not dst, src` is a special case: `~x = 0xFFFFFFFF - x`, so it expands to the
single ULQ instruction `dst, neg1, src`. It does not go through the bit loop.

The shift macros `shl`, `shr` (logical), and `sar` (arithmetic) are 3-address
loops. `shl` is cheap (each step is `add x, x, x`); `shr` and `sar` halve via
`udivmod` with divisor 2, so each one-bit shift costs ~32 inner-loop iterations.

---

## 9. I/O and Halting

The simulator defines four MMIO addresses:

| Address | Read | Write |
|---------|------|-------|
| `0xFFFFFFFA` | always 0 | low 8 bits → UART output stream |
| `0xFFFFFFFB` | always 1 (UART out ready) | ignored |
| `0xFFFFFFFC` | next input byte (0 if EOF) | ignored |
| `0xFFFFFFFD` | 1 if input byte buffered, 0 otherwise | ignored |
| `0xFFFFFFFF` | (untested) | halts immediately, before write |

The library exposes:

```asm
%macro uart_put r:    UART, r, zero         ; write byte
%macro uart_get r:    r, UART_IN, zero      ; blocking read
%macro halt:          HALT, zero, zero, 0
```

A nonblocking read can be assembled by polling `UART_IN+1` (the in-ready flag) before
reading `UART_IN`, but the library does not yet wrap that pattern.

---

## 10. Composing Larger Programs

The hard part of writing ULQ code is not the individual instructions but laying out
hundreds of them so a human can follow what is happening. The remainder of this section
collects principles that turn out to keep large demos like
[07_rpn.s](demos/07_rpn.s) and [08_stc.s](demos/08_stc.s) legible.

### 10.1 Prefer fall-through to branch

The raw `ble` takes the branch in the "edge" case. Lay out code so the normal continuation
falls through and the exceptional path branches away. From [07_rpn.s](demos/07_rpn.s):

```asm
    bge ch, lib_ascii_0, dighi   ; ch ≥ '0' → goto dighi
    jmp readl                    ; ch < '0' → not a digit; back to read loop
dighi:
    bgt ch, cdig9, readl         ; ch > '9' → back to read loop
    ...                          ; fall through into the digit-handling code
```

The fall-through is the *common* path inside the dispatcher.

### 10.2 Fall-through dispatchers

A multi-way switch on a token decays into a chain of `beq sym, cX, handler` falling through
to the next comparison if it misses. From the same demo:

```asm
    sym, cplus, zero
    beq wi, sym, doadd
    sym, cminus, zero
    beq wi, sym, dosub
    sym, cstar, zero
    beq wi, sym, domul
    ...
    jmp clrtok                   ; nothing matched — discard the token
```

Each test costs 2–3 instructions; the unmatched-case jump at the bottom acts as the
default branch.

### 10.3 Loops as test / body / jmp-top

The reliable loop shape is three blocks:

```asm
loop:
    bge counter, limit, done     ; loop guard
    ...body...
    jmp loop
done:
    ...
```

Don't try to fuse the guard into the body. The fused version always saves an instruction
or two and always becomes unreadable.

### 10.4 Globals first, stack only for re-entrancy

Plain memory cells are simpler than the stack. Use globals (`a`, `b`, `prod`, …) for
straight-line code that doesn't recurse. The library's `mul` uses globals (`lma`, `lmb`,
`lmp`) — a "by-reference globals" calling convention that costs no stack manipulation.

Switch to the stack when a routine must call itself or call a routine that may call it,
or when the depth is data-dependent.

### 10.5 Save `ra` around every nested call

A routine receives its return address in `ra`. The moment it calls anything else, `ra` is
clobbered. The safe pattern is to save it to a scratch on entry and restore it before
returning:

```asm
my_routine:
    tmp1, ra, zero            ; save
    ...                       ; do work, including more calls
    ra, tmp1, zero            ; restore (still in tmp1 if nothing trampled it)
    ; ...return jmp...
```

`tmp1` is fine for one level. For deeper nesting, push to a return stack — which is
exactly what `enter` does in [stack.s](lib/stack.s).

### 10.6 Name your scratch

`tmp1, tmp2` are global and unowned. As soon as two routines share them across a call,
data can be silently corrupted. The library convention is to give each routine its own
named cells (`pmv, pdig, pidx, pchr, padr` in [puts.s](lib/puts.s); `lma, lmb, lmi, lmp`
in [arith.s](lib/arith.s)). This costs a few words of memory and prevents most aliasing bugs.

### 10.7 Hide indirection behind macros

A raw `load+1, ptr, zero / load: dst, 0, zero` pattern is correct but invisible — the
reader has to recognise that the next instruction is a trampoline. Where the pattern
repeats, wrap it. `push`/`pop`/`peek` in core.s are exactly such wrappers; without them
every demo would have triplicated trampolines.

### 10.8 Layout by section

Use `.org` to keep data, code, and stack on disjoint pages so address arithmetic is local
and obvious. The convention in `lib/core.s`:

- `0x00..0x3F` — library cells (runtime data, scratch, division/bitwise routine state;
  `lib/stack.s` claims `0x25..0x26` and `0x38..0x3A` from this region when included)
- `0x40..0x7F` — per-program cells
- `0x80..` — code (universal; library routines included via `lib/subs.s`
  continue here after the program's `halt`)
- `0x400..0x7FF` — leaf-level data stack (`sp` from core.s, starts at `0x7FF`, grows down)
- `0x10000..0x10FFF` — STC data stack (`dstk` from stack.s, default top `0x10FFF`)
- `0x11000..0x11FFF` — STC return stack (`rstk` from stack.s, default top `0x11FFF`)

A new demo following this layout starts predictably:

```asm
%include "../lib/core.s"

.org 0x40
my_var: .word 0
...

.org 0x80
main:
    ...
```

---

## 11. Stack-Oriented Code: Subroutine-Threaded Forth

Once `push`/`pop` and one-instruction `call`/`enter`/`rets` are in hand, a Forth-style
discipline becomes natural. The [lib/stack.s](lib/stack.s) layer provides exactly that:

| Macro | Effect |
|-------|--------|
| `call target` | One-instruction leaf call to `target` (writes ra, branches). |
| `enter` | Word prologue: push ra onto the return stack. |
| `rets` | Word epilogue: pop ra and jump through it. |
| `push stk, val` | Push `mem[val]` onto the stack named by pointer cell `stk`. |
| `pop  stk, dest` | Pop top of `stk` into `dest`. |
| `peek stk, dest` | Copy top of `stk` to `dest` without popping. |
| `push stk, [42]` | Push the literal 42 (the litpool `[…]` form works as the value). |
| `dup  stk` | `( a -- a a )`        Duplicate top. |
| `drop stk` | `( a -- )`            Discard top. |
| `swap stk` | `( a b -- b a )`      Swap top two. |
| `over stk` | `( a b -- a b a )`    Copy 2nd-from-top to top. |
| `rot  stk` | `( a b c -- b c a )`  Rotate top three. |

All stack macros take the stack-pointer cell as their first argument, so the same
vocabulary works on multiple independent stacks. The library defines two by default:
`dstk` (the data stack, default top `0x10FFF`) and `rstk` (the return stack, default top
`0x11FFF`). Both ranges are configurable via `%define DSTACK_TOP` / `%define RSTACK_TOP`
before `%include "../lib/stack.s"`.

Every word in this discipline obeys the same shape:

```asm
my_word:
    enter
    ...body, calls other words, manipulates the data stack...
    rets
```

…and is called the same way:

```asm
    call my_word
```

The key property: because every call writes the return address through the same `ra`
cell, and `enter` immediately pushes that cell onto the return stack, **calls nest
naturally to any depth**. The return stack does the bookkeeping that the single `ra`
register cannot.

**Hidden `ra` clobber.** Several library wrappers (`mul`, `div`/`mod`, `print`,
`uart_put` via `putc`, …) do an internal `call` to a leaf subroutine and therefore
overwrite `ra`. Any word that uses such a macro must use `enter`/`rets` even if it
contains no explicit `call`; using `retl` would jump through a stale `ra`.

### The full demo

[demos/08_stc.s](demos/08_stc.s) shows the discipline in action:

```asm
main:
    push dstk, [5]
    push dstk, [7]
    call add_word
    call print_word
    halt

add_word:                  ; ( a b -- a+b )  leaf
    pop  dstk, a
    pop  dstk, b
    add  sum, a, b
    push dstk, sum
    retl

print_word:                ; ( n -- )  non-leaf: print clobbers ra
    enter
    pop  dstk, a
    print a
    rets
```

The comments in parentheses are Forth-style "stack effect" annotations: the data stack
before `--` and after. Reading the demo top to bottom, the program does what its surface
syntax says — there is no spaghetti even though every line underneath is several ULQ
instructions of indirection and self-modification. Note that `add_word` makes no internal
call and uses `retl` (leaf return), while `print_word` calls `print` (which clobbers `ra`)
and therefore uses `enter`/`rets`.

### Why this works on a no-indirection machine

Each piece of the discipline collapses to ideas from the earlier sections:

- `call` is the negative-return-address trick (§7) wrapped in a macro.
- `enter` is `push rstk, ra` — that is, indirect-store through `rstk` (§6).
- `rets` is `pop rstk, ra` followed by the patched-jump idiom (§7).
- `push`/`pop`/`peek` over `dstk` are the stack macros from §6.
- `dup`/`drop`/`swap`/`over`/`rot` compose `push`/`pop`/`peek` (and one direct
  address-arithmetic step for `over`) using dedicated `stk_t0..stk_t2` scratch cells.

Self-modifying trampolines are invisible to the writer of `add_word`; they are doing
all the work, but each level of abstraction encapsulates the one below.

### Limits

This is *strict* subroutine-threaded code, not direct-threaded or token-threaded. Every
word's body is straight-line ULQ — calls go to labelled subroutines, not to dictionary
entries. There is no interpreter; the assembler resolves all "word names" at link time.
A more dynamic Forth (with a dictionary you can extend at runtime) would need indirect
calls, which means another patched-trampoline layer on top of `call`.

---

## 12. Worked Example

A program that computes `1 + 2 + … + N` and prints the sum, demonstrating most of the
patterns:

```asm
; Sum of 1..N using a downward counter.
;
; n     — the target N
; sum   — running total (output)
; cnt   — loop counter, walks N → 1
;
; After halt, `sum` holds N(N+1)/2 and "55\n" is printed for N=10.

%include "../lib/core.s"

.org 0x30
n:    .word 10
sum:  .word 0
cnt:  .word 0

.org 0x40
main:
    mov cnt, n              ; cnt = N
    sum, zero, zero         ; sum = 0

loop:
    beq cnt, zero, done     ; while cnt != 0
    add sum, sum, cnt       ;   sum += cnt
    dec cnt                 ;   cnt--
    jmp loop

done:
    print sum               ; uses ra; safe at end-of-program
    halt

%include "../lib/subs.s"
```

The control flow reads top-to-bottom: initialise → guarded loop → exit → print → halt.
Underneath, this expands to roughly 30 ULQ instructions: every `add` is two, every `dec`
is one, `beq` is two, `jmp` is one, `print` is several plus the called routine. The
macros hide that. The comments next to each macro describe the *intent* — which is all
the reader needs to follow it.

For deeper examples in the same style, walk through the demos in order:

1. [01_complement.s](demos/01_complement.s) — single operations
2. [02_branches.s](demos/02_branches.s) — every comparison
3. [03_arith.s](demos/03_arith.s) — multiplication and decimal output
4. [04_leafcall.s](demos/04_leafcall.s) — the call/return trick stripped bare
5. [05_indirect.s](demos/05_indirect.s) — indirection without any other machinery
6. [06_stack.s](demos/06_stack.s) — push/pop directly
7. [07_rpn.s](demos/07_rpn.s) — a full token-driven program
8. [08_stc.s](demos/08_stc.s) — Forth-style words

---

## 13. Quick Reference

### Arithmetic, by cost

| Op | Cost | Form |
|----|------|------|
| nop | 1 | `zero, zero, zero` |
| zero D | 1 | `D, zero, zero` |
| set D, V | 1 | `D, V, zero` |
| neg D, X | 1 | `D, zero, X` |
| sub D, A, B | 1 | `D, A, B` |
| inc D | 1 | in-place; `D, D, neg1` |
| dec D | 1 | in-place; `D, D, one` |
| mov D, S | 2 | negate, negate-back via `tmp1` |
| add D, A, B | 2 | negate B into `tmp1`, then subtract |
| shl1 D, X | 2 | `add D, X, X` (double) |
| abs D, X | 4–6 | test high bit, conditional negate |
| min D, A, B | 5–7 | conditional move from loser |
| max D, A, B | 5–7 | conditional move from winner |
| eq D, A, B | 7 | two branches, set 0 or 1 |
| neq D, A, B | 7 | two branches, set 0 or 1 |
| cmpu D, A, B | ~11 | branch tree → −1/0/+1 |
| cmps D, A, B | ~19 | sign-bias + `cmpu` branch tree |
| mul D, A, B | O(B) | repeated-add loop ([arith.s](lib/arith.s)) |
| div D, A, B | ~320 | 32-iter binary division ([arith.s](lib/arith.s)) |
| mod D, A, B | ~320 | 32-iter binary division ([arith.s](lib/arith.s)) |
| divmod DQ, DR, A, B | ~320 | as above, both results |
| idiv D, A, B | ~340 | sign-adjust + `udivmod` ([arith.s](lib/arith.s)) |
| imod D, A, B | ~340 | sign-adjust + `udivmod` ([arith.s](lib/arith.s)) |
| idivmod DQ, DR, A, B | ~340 | as above, both results |

### Bitwise, by cost

| Op | Cost | Notes |
|----|------|-------|
| not D, X | 1 | `D, neg1, X`; free, no loop |
| shl D, X, N | O(N)·2 | double in a loop ([bits.s](lib/bits.s)) |
| and D, A, B | ~160 | 32-iter bit loop ([bits.s](lib/bits.s)) |
| or D, A, B | ~160 | 32-iter bit loop ([bits.s](lib/bits.s)) |
| xor D, A, B | ~160 | 32-iter bit loop ([bits.s](lib/bits.s)) |
| shr D, X, N | O(N)·320 | N × `udivmod` by 2 ([bits.s](lib/bits.s)) |
| sar D, X, N | O(N)·320 | as `shr`, sign bit re-inserted each step |

### Control flow, by cost

| Op | Cost | Form |
|----|------|------|
| jmp tgt | 1 | `zero, zero, zero, tgt` |
| ble A, B, tgt | 1 | the raw instruction (unsigned ≤) |
| bge A, B, tgt | 1 | `ble` with swapped operands (unsigned ≥) |
| bz X, tgt | 1 | `tmp1, X, zero, tgt` |
| bgt A, B, tgt | 2 | `ble` skip, then `jmp` (unsigned >) |
| bnz X, tgt | 2 | `ble` skip, then `jmp` |
| beq A, B, tgt | 3 | two `ble`s with intermediate skip |
| blt A, B, tgt | 4 | strict unsigned less-than (skip + jmp + ble + jmp) |
| bne A, B, tgt | 4 | strict inequality (skip + jmp + skip + jmp) |
| bles A, B, tgt | 5 | sign-bias setup (4) + `ble` (signed ≤) |
| bges A, B, tgt | 5 | sign-bias setup (4) + `bge` (signed ≥) |
| bgts A, B, tgt | 6 | sign-bias setup (4) + `bgt` (signed >) |
| blts A, B, tgt | 8 | sign-bias setup (4) + `blt` (signed <) |
| halt | 1 | `HALT, zero, zero, 0` |

### Indirection, by cost

| Op | Cost | Form |
|----|------|------|
| ld dst, ptr | 2 | `ld dst, ptr` — patch A field, then load |
| st ptr, src | 2 | `st ptr, src` — patch D field, then store |
| push stk, val | 3 | patch + store + dec |
| pop stk, dest | 3 | inc + patch + load |
| peek stk, dest | 4 | inc + patch + load + dec |

### Stack words (lib/stack.s)

Generic over the stack-pointer cell; all use the shared `stk_t0..stk_t2` scratch cells.

| Op | Cost | Effect |
|----|------|--------|
| `dup  stk` | 7 | `( a -- a a )`        peek + push |
| `drop stk` | 1 | `( a -- )`            inc `stk` only |
| `swap stk` | 12 | `( a b -- b a )`     pop + pop + push + push |
| `over stk` | 7 | `( a b -- a b a )`   addr-compute + `ld` + push |
| `rot  stk` | 18 | `( a b c -- b c a )` 3 pops + 3 pushes |

### Calls

| Op | Cost | Mechanism |
|----|------|-----------|
| `call target` | 1+1w | negative-return-address into `ra`; 1 instr + 1 data word |
| `retl` | 2 | patch N field of `ret_jmp`, jump through it |
| `enter` (re-entrant) | 3 | `push rstk, ra` |
| `rets` (re-entrant) | ~5 | `pop rstk, ra` + `retl` |

### I/O

| Op | Cost | Form |
|----|------|------|
| uart_put r | 1 | `UART, r, zero` |
| uart_get r | 1 | `r, UART_IN, zero` |

### Runtime cells in core.s (and stack.s)

Addresses are not part of the ABI — refer to cells by name. They are listed here only as
an aid for reading memory dumps and listings.

| Cell | Address | Holds | Used for |
|------|---------|-------|----------|
| `zero` | 0x00 | 0 | Pseudo-immediate 0; also the 4-word boot trampoline (`zero..zero+3`) |
| `neg1` | 0x04 | 0xFFFFFFFF | Pseudo-immediate −1 (`inc`) |
| `one` | 0x05 | 1 | Pseudo-immediate 1 (`dec`) |
| `tmp1`, `tmp2` | 0x06–0x07 | scratch | Anonymous destinations for macros |
| `ra` | 0x08 | — | Return-address register |
| `sp` | 0x09 | 0x7FF | Leaf-level data-stack pointer (independent of dstk/rstk) |
| `lib_ascii_0`, `lib_ascii_space`, `lib_ascii_lf`, `lib_const_10` | 0x0A–0x0D | constants | Library ASCII / numeric constants |
| `lib_digit_cnt`, `lib_digit0..lib_digit11`, `lib_digit_base` | 0x0E–0x1B | scratch | `itoa`/`putdigs` digit buffer (12 words + base) |
| `lma`, `lmb`, `lmi`, `lmp` | 0x1C–0x1F | scratch | Multiplication I/O |
| `pmv`, `pdig`, `pidx`, `pchr`, `padr` | 0x20–0x24 | scratch | Print/output scratch |
| `dstk` (stack.s) | 0x25 | `DSTACK_TOP` (0x10FFF) | STC data-stack pointer |
| `rstk` (stack.s) | 0x26 | `RSTACK_TOP` (0x11FFF) | STC return-stack pointer |
| `sign_bias` | 0x27 | 0x80000000 | Signed-branch bias constant |
| `tmps` | 0x28 | scratch | Signed-branch / inline-macro scratch |
| `lba`, `lbb`, `lbr`, `lbc`, `lbm`, `lbt` | 0x29–0x2E | scratch | Bitwise subroutine I/O |
| `lda`, `ldb`, `ldq`, `ldr`, `ldi` | 0x2F–0x33 | scratch | Division subroutine I/O |
| `idsa`, `idsb`, `idra`, `lsra` | 0x34–0x37 | scratch | Private cells for `idivmod` and `lshr`/`lsar` |
| `stk_t0`, `stk_t1`, `stk_t2` (stack.s) | 0x38–0x3A | scratch | Forth-style stack-word scratch (`dup`/`swap`/`over`/`rot`) |
