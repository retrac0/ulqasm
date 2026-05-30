# ULQASM Manual

ULQASM is an assembler and linker for the **OISC-32** architecture: a one-instruction-set
computer with 32-bit word-addressed memory. This manual covers the assembly language, the
preprocessor, the command-line tools, the relocatable object format, and the simulator.

---

## Table of Contents

1. [Architecture Overview](#1-architecture-overview)
2. [Assembly Language](#2-assembly-language)
   - 2.1 [Source File Structure](#21-source-file-structure)
   - 2.2 [Labels](#22-labels)
   - 2.3 [The Instruction](#23-the-instruction)
   - 2.4 [Directives](#24-directives)
   - 2.5 [Expressions](#25-expressions)
3. [Preprocessor](#3-preprocessor)
   - 3.1 [`%include`](#31-include)
   - 3.2 [`%define`, `%set`, `%undef`](#32-define-set-undef)
   - 3.3 [`%macro` / `%endm`](#33-macro--endm)
   - 3.4 [`%gensym`](#34-gensym)
   - 3.5 [Conditional Assembly](#35-conditional-assembly)
4. [Toolchain](#4-toolchain)
   - 4.1 [`ulqas` — Assembler](#41-ulqas--assembler)
   - 4.2 [`ulqld` — Linker](#42-ulqld--linker)
5. [Object File Format](#5-object-file-format)
6. [Simulator](#6-simulator)
7. [Example Programs](#7-example-programs)
8. [Ambiguities and Known Issues](#8-ambiguities-and-known-issues)

---

## 1. Architecture Overview

OISC-32 is a **one-instruction-set computer** with a 32-bit, word-addressed memory space.
Every instruction is exactly four consecutive words:

```
[ d, a, b, n ]
```

Execution semantics:

```
mem[d] ← (mem[a] − mem[b]) mod 2³²
if mem[a] ≤ mem[b]:                 (unsigned comparison)
    pc ← n          (branch taken)
else:
    pc ← pc + 4     (fall through to next instruction)
```

The branch is taken when the subtraction result is zero or borrows (i.e. when
`mem[a] ≤ mem[b]` as unsigned values). Equality counts as a taken branch. This single
operation is enough to implement all arithmetic, logic, and control flow.

**Memory model:**
- Addresses are 32-bit unsigned word indices (0–0xFFFFFFFF).
- Words are 32-bit unsigned values, stored in memory and written as 32-bit integers.
- Uninitialized words read as 0.

**Memory-mapped I/O:**

| Address | Name | Read | Write |
|---------|------|------|-------|
| `0xFFFFFFFA` | UART out | always 0 | low 8 bits → UART output stream |
| `0xFFFFFFFB` | UART out-ready | always 1 (output is always ready) | ignored |
| `0xFFFFFFFC` | UART in | next input byte (0 on EOF) | ignored |
| `0xFFFFFFFD` | UART in-ready | 1 if an input byte is buffered, 0 otherwise | ignored |
| `0xFFFFFFFF` | Halt | (untested) | stops execution immediately, before the write completes |

**Register and instruction conventions:**

OISC-32 has no hardware registers and no named opcodes. The assembler assigns no built-in
meaning to any identifier. In practice, [lib/core.s](lib/core.s) reserves a small set of
named memory cells starting at address 0 that act as pseudo-registers:

- `zero` (0x00) — always 0
- `neg1` (0x04) — 0xFFFFFFFF (used by `inc`)
- `one` (0x05) — 1 (used by `dec`)
- `tmp1`, `tmp2` (0x06, 0x07) — anonymous scratch
- `ra` (0x08) — return-address register set by `call`
- `sp` (0x09) — leaf-level data-stack pointer (`0x7FF`, grows down)

Synthetic instructions (`add`, `mov`, `jmp`, `beq`, …) are macros that expand to one or
more raw ULQ instructions; they all live in `lib/core.s`. See
[ISA.md](ISA.md) for the full set of conventions and the complete cell layout.

---

## 2. Assembly Language

### 2.1 Source File Structure

- Encoding: UTF-8 text.
- One statement per line. Blank lines are ignored.
- Comments begin with `;` and extend to the end of the line. A `;` inside a string
  literal (`"..."`) is not a comment.

### 2.2 Labels

A label binds a name to the current address counter value.

```
label:  d, a, b     ; label points to this instruction
```

Rules:
- One or more labels may appear before a mnemonic on the same line.
- Label syntax: starts with `[A-Za-z_]`, followed by zero or more `[A-Za-z0-9_]`.
- Duplicate label definitions in the same translation unit are an error.
- Labels default to *local* visibility; use `.global` to export across object files.

### 2.3 The Instruction

The assembler recognises **one instruction** — the OISC-32 subtract-and-branch — in three
syntactic forms. In all forms, every field is an expression that evaluates to a 32-bit
address (typically a label or `%define`d constant).

#### Single-word form

```
expr
```

Emits a single word whose value is `eval(expr)`. This is useful for embedding a raw address
or datum, not for a full instruction.

#### 3-field form (implicit branch target)

```
d, a, b
```

Emits four words: `[eval(d), eval(a), eval(b), pc+4]`.

The branch target `n` is set to the address immediately following this instruction (the
"fall-through" address). Use this form when the operation always continues to the next
instruction regardless of the subtraction result — or when the branch target is patched
separately.

#### 4-field form (explicit branch target)

```
d, a, b, n
```

Emits four words: `[eval(d), eval(a), eval(b), eval(n)]`.

All four fields are explicit. This is the full instruction form, used when the branch
target differs from the fall-through address.

**Note on parsing:** The parser splits at the first space to extract the `d` field. If
the `d` field is written with a trailing comma (as in `d, a, b`), the comma is stripped
before evaluating `d`. Consequently, the fields are separated by commas — there is no
separate mnemonic column.

**Invalid form:** A 2-field form (`d, a`) is explicitly rejected. An instruction requires
either 1 field (raw word), 3 fields (with implicit n), or 4 fields (with explicit n).

**Examples** (assuming `sub`, `r1`, `r2`, `done` are all defined as addresses):

```asm
; 4-field: subtract r2 from r1, branch to 'done' if r1 > r2
sub, r1, r2, done

; 3-field: same subtraction, fall through if r1 <= r2
sub, r1, r2

; raw word: emit the address of 'done' as a literal data word
done
```

### 2.4 Directives

Directives begin with `.` and control the assembler state. They emit no instruction words
unless otherwise noted.

#### `.section NAME`

Switch to the named section. All subsequent statements are placed in that section.

```asm
.section text     ; switch to (or create) the "text" section
.section data     ; switch to the "data" section
```

The default section at the start of each file is `text`.

#### `.org EXPR`

Set the address counter to `EXPR` (must be in 0–0xFFFFFFFF). Does not emit any words;
gaps relative to the previous address are filled with zeros in the flat binary output and
with `zero` records in object files.

```asm
.org 0o1000     ; position at word address 512 (octal 1000)
```

#### `.align N`

Advance the address counter to the next multiple of `N` (N ≥ 1), emitting zero-fill words
as needed. If the address is already aligned, nothing is emitted.

```asm
.align 4        ; align to a 4-word boundary
```

#### `.word EXPR [, EXPR ...]`

Emit one or more literal words. At least one value is required.

```asm
.word 0         ; emit a single zero word
.word 1, 2, 3   ; emit three consecutive words
.word myLabel   ; emit the address of myLabel as a word (with relocation in object mode)
```

#### `.str "STRING"`

Emit the UTF-8 byte sequence of `STRING`, one byte per word (no null terminator).

Supported escapes: `\n` (newline, 0x0A), `\\` (backslash). No other escape sequences are
recognised.

```asm
.str "hello\n"  ; emit 6 words: 0x68 0x65 0x6C 0x6C 0x6F 0x0A
```

#### `.strz "STRING"`

Same as `.str` but appends one zero word as a null terminator.

#### `.fill COUNT [, VALUE]`

Emit `COUNT` copies of `VALUE` (default 0). COUNT must be non-negative.

```asm
.fill 8         ; eight zero words
.fill 4, 0xFF   ; four words each containing 0xFF
```

#### `.global SYM [, SYM ...]` / `.globl SYM [, SYM ...]`

Mark the named symbols as globally visible. They will be exported in object files and
available for cross-file linking. Both spellings are accepted.

```asm
.global main, _start
```

#### `.local SYM [, SYM ...]`

Explicitly mark symbols as local. Symbols that are not declared `.global` or `.local` are
local by default; this directive is provided for documentation purposes.

### 2.5 Expressions

Expressions are evaluated at assembly time and may appear in operands, `.word`, `.org`,
`.align`, `.fill`, and conditional directives. Results are masked to 32 bits.

**Literals:**

| Syntax | Base | Example |
|--------|------|---------|
| `42` | Decimal | `42` → 42 |
| `0xFF` | Hexadecimal | `0xFF` → 255 |
| `0o17` | Octal | `0o17` → 15 |
| `0b1010` | Binary | `0b1010` → 10 |

**Labels** are looked up in the current symbol table.

**Operators** (lowest to highest precedence):

| Precedence | Operator(s) | Description |
|-----------|-------------|-------------|
| 1 | `\|` | Bitwise OR |
| 2 | `^` | Bitwise XOR |
| 3 | `&` | Bitwise AND |
| 4 | `<<`, `>>` | Left/right shift |
| 5 | `+`, `-` | Addition, subtraction |
| 6 | `*`, `/`, `//`, `%` | Multiply, divide (truncated), divide (same as `/`), remainder |
| 7 | `-`, `+`, `~` | Unary negate, unary plus, bitwise NOT |

Parentheses `()` override precedence. There is no boolean NOT; use `~` for bitwise complement.

Note: `/` and `//` are both integer (truncating) division. They produce identical results.

---

## 3. Preprocessor

Preprocessor directives begin with `%`. They are processed before address assignment and
encoding. The full pipeline, in order:

1. `expandIncludes` — resolve `%include` directives
2. `collectMacroDefs` — extract `%macro` … `%endm` definitions
3. `expandMacros` — substitute macro call sites
4. `stripLines` — remove directive lines and blanks
5. `resolveDefines` — evaluate `%ifdef` / `%ifndef` / `%ifeq` / `%ifneq` blocks and
   collect `%define` / `%set` / `%undef` in a single source-order pass, so each
   conditional sees exactly the definitions that precede it
6. `substitute` — replace `%define` names with their values
7. `assignAddresses` — address counter and label layout

### 3.1 `%include`

```
%include "path/to/file.s"
```

Inserts the named file's content at this point. The path is resolved relative to the
directory containing the file that contains the `%include` directive. If the file is not
found there, each directory supplied via `-I` is tried in order.

Demos use `%include "../lib/core.s"`; leaf routines are pulled in via
`%include "../lib/subs.s"` after `halt` when needed.

Circular includes (a file including itself, directly or indirectly) are detected and
reported as an error.

### 3.2 `%define`, `%set`, `%undef`

```
%define NAME VALUE      ; introduce or replace NAME
%set    NAME VALUE      ; alias of %define; signals intent to overwrite
%undef  NAME            ; remove NAME from the define table
```

`%define` (and its alias `%set`) bind `NAME` to a text substitution. After the
`substitute` phase, every occurrence of `NAME` as a complete word (not a substring of a
longer identifier) is replaced with `VALUE`.

- If `VALUE` is omitted, `NAME` is defined with value `1` (matching the CLI `-D NAME` behaviour).
- `%define`, `%set`, and `%undef` lines are removed from the source before assembly.
- CLI flag `-D NAME=VALUE` defines a symbol from the command line; `-D NAME` (no value)
  defines with value `1`. CLI definitions take priority over in-file definitions.
- The three directives are processed in source order, interleaved with the
  conditional directives (§3.5), while building the define table; the final table
  is what `substitute` applies for global replacement.
- A `%define` / `%set` / `%undef` inside an inactive conditional branch has no
  effect, and an `%ifdef` / `%ifndef` sees only the definitions that precede it in
  source order. This makes the idiomatic default guard
  `%ifndef NAME` / `%define NAME default` / `%endif` leave an earlier definition of
  `NAME` intact — including one supplied before an `%include` that pulls in the guard.
- `%undef` is useful when paired with `%ifdef` / `%ifndef`: after `%undef NAME`, any
  later `%ifndef NAME` block is included.

### 3.3 `%macro` / `%endm`

```
%macro NAME NPARAMS
    body line 1
    body line 2
%endm
```

Defines a multi-line macro named `NAME` with `NPARAMS` positional parameters referenced
as `%1`, `%2`, … inside the body.

Named parameters are also supported:

```
%macro NAME param1, param2
    ; use param1 and param2 by name
%endm
```

**Invocation:**

```
NAME arg1, arg2
```

Arguments are comma-separated. The argument count must match the parameter count exactly.

**Label handling:** If one or more labels precede the macro call, they are prepended to
the first non-empty line of the expanded body.

**Restrictions:**
- Macro definitions may not be nested (`%macro` inside a `%macro` body is an error).
- Redefining a macro is an error.
- Direct and mutual recursion (A→A, or A→B→A) are both detected and reported as an error.

### 3.4 `%gensym`

```
%gensym NAME[, NAME ...]
```

Valid only inside a `%macro` body. Each named identifier is rewritten throughout the
remainder of the macro body to a unique label name of the form `__g_NAME_N`, where N is
a monotonically increasing counter shared across the whole compilation unit. The
`%gensym` line itself is dropped from the output.

This lets a macro that needs a local label (e.g. a return-address calculation, a
jump-over scratch site) generate one without the caller passing a unique name.

**Example — generic leaf call:**

```asm
%macro call target
    %gensym ret
    ra, zero, $+4, target
    .word 0 - (ret)
ret:
%endm

call abs_func      ; expands once
call abs_func      ; second call gets a different __g_ret_*
```

Each invocation produces a fresh `__g_ret_<N>` so the two expansions do not collide.
See [lib/stack.s](lib/stack.s) for the full subroutine-threaded-code layer built on this
primitive, and [§7.1](#71-subroutine-threaded-code) for usage.

### 3.5 Conditional Assembly

```asm
%ifdef NAME          ; assembled if NAME is defined (by %define or -D)
%ifndef NAME         ; assembled if NAME is NOT defined
%ifeq EXPR1 EXPR2    ; assembled if EXPR1 == EXPR2
%ifneq EXPR1 EXPR2   ; assembled if EXPR1 != EXPR2
%endif               ; closes any of the above
```

Conditionals may be nested. Every opened block must be closed with `%endif`.

**Important:** `%ifeq` and `%ifneq` evaluate their operands using numeric expressions only.
Assembly labels are not available at this point in the pipeline; only numeric literals and
values from `%define` / `-D` substitutions are accessible. Using a label name will produce
an "undefined label" error with a note explaining the restriction.

---

## 4. Toolchain

### 4.1 `ulqas` — Assembler

```
ulqas [-c] [-o OUTPUT] [-I DIR] [-D NAME[=VALUE]] INPUT
```

| Flag | Effect |
|------|--------|
| `-c` | Produce a relocatable object file (`.o`) instead of a flat binary. |
| `-o OUTPUT` | Output file path. Default: input path with extension replaced by `.bin` (or `.o` with `-c`). |
| `-I DIR` | Add a directory to the include search path. May be repeated. `-IDIR` (no space) is also accepted. |
| `-D NAME[=VALUE]` | Define a preprocessor symbol. If `=VALUE` is omitted, the value is `1`. |
| `INPUT` | Single input source file (required). |

**Without `-c`:** Reads `INPUT`, runs the full assembler pipeline (preprocessor → layout →
encoding), and writes a flat little-endian binary. Symbols from other files cannot be
referenced (forward references must be resolved within the single file). This is the
fastest path for single-file programs.

**With `-c`:** Produces a relocatable object file containing the encoded section data,
symbol definitions, source annotations, and relocation records. Multiple object files can
be linked together with `ulqld`.

Errors are written to stderr in the format `file:line: message`. Exit code 1 on any error.

**Binary format:** Each 32-bit word is written as four bytes in little-endian order (LSB
first). The binary is a contiguous image starting from address 0; gaps from `.org` or
`.align` are zero-filled.

**Example:**

```sh
ulqas -o examples/sum.bin examples/sum.s
ulqas -c -o sum.o sum.s
ulqas -I include/ -D DEBUG=1 -o out.bin main.s
```

### 4.2 `ulqld` — Linker

```
ulqld [-o OUTPUT] [--text=ADDR] INPUT...
```

| Flag | Effect |
|------|--------|
| `-o OUTPUT` | Output file path. Default: `a.out`. |
| `--text=ADDR` | Base address of the `text` section. Default: `0`. |
| `--NAME=ADDR` | Base address of any other section named `NAME`. |
| `INPUT...` | One or more object files to link (required). |

`ADDR` is parsed as: `0xHEX` or `0XHEX` (hex), `0oOCT` or `0OOCT` (octal), or plain
decimal. A bare leading zero is **not** octal (unlike C); use the `0o` prefix for octal.

**Section layout:**
- Sections are ordered by the first occurrence of each section name across all input files.
- Contributions to the same section from multiple input files are concatenated in
  input-file order.
- Use `--text=ADDR` or the general `--NAME=ADDR` form to set base addresses. Sections
  without an explicit base default to address 0.

**Symbol resolution** (tried in order):
1. Local symbol defined in the same object file.
2. Global (`LkGlobal`) or weak (`LkWeak`) symbol visible across all inputs. A strong global
   silently overrides a weak definition; weak+weak keeps the first; global+global errors.
3. Unique-name fallback: if a local symbol with the given name appears in exactly one
   location across all inputs, it is resolved even without being declared global. This
   allows single-file builds assembled with `-c` to reference all labels.

**Errors reported:** undefined symbol, duplicate global definition, object parse error,
section address out of range.

**Map file:** `linkObjectFiles` returns a `LinkResult` that can be formatted as a
human-readable map file via `renderMap`. The map lists input files, section placements
(base address and size), and all symbols sorted by address. The `ulqld` CLI does not
currently write a map file, but the library supports it.

---

## 5. Object File Format

Object files are plain UTF-8 text. The format is versioned; the current version is **2**.
Tools should reject objects with an unrecognised version number.

### Overall structure

```
oisc-obj 2
source "path/to/source.s"
source "path/to/other.s"
section text
  <records>
endsec
section data
  <records>
endsec
```

### Records

Records appear inside a `section` … `endsec` block, one per line, indented.

#### `word N`

A single 32-bit word with value `N` (written in hex, e.g. `word 0x0000001A`).

#### `zero N`

A run of `N` consecutive zero words. Equivalent to `N` individual `word 0x00000000` records
but more compact.

#### `sym NAME LINKAGE`

Declares a symbol at the current section offset.

`LINKAGE` is one of: `local`, `global`, `extern`, `weak`.

- `local` — visible only within this object file.
- `global` — exported; visible to all inputs during linking.
- `extern` — expected to be provided by another object file; no address is stored.
- `weak` — a global symbol that does not conflict with a strong `global` definition (see
  [§8](#8-ambiguities-and-known-issues) for a caveat about current weak semantics).

#### `loc FILE LINE`

A source-location annotation. Applies to the words that follow it until the next `loc`
record. Used by the assembler listing and debuggers; has no effect on the binary output.

#### `reloc KIND SYM ADDEND`

A relocation record that patches the **immediately-preceding** `word` record. Two kinds:

- `reloc word SYM +ADDEND` — replace the preceding word with `address(SYM) + ADDEND`
  (absolute 32-bit address).
- `reloc self "" +ADDEND` — replace the preceding word with `section_base + placeholder + ADDEND`,
  where `placeholder` is the value stored in the preceding word. Used for the implicit
  `n = pc+4` field in 3-field instructions, where the placeholder holds the section-local
  offset of the next instruction.

### Example object file

```
oisc-obj 2
source "examples/sum.s"
section text
  loc examples/sum.s 15
  word 0x00000000
  reloc word and +0
  word 0x00000000
  reloc word r1 +0
  word 0x00000000
  reloc word r0 +0
  word 0x00000000
  reloc self "" +0
endsec
```

---

## 6. Simulator

### 6.1 Pure Haskell Simulator

`Ulqasm.Sim` provides an in-process simulator used by the test suite.

```haskell
simulate :: Int -> [Int] -> SimResult

data SimResult
  = SimOK       { srMem :: IntMap Int, srCycles :: Int }
  | SimMaxCycles { srMem :: IntMap Int }
  | SimError    String
```

- The word list is loaded at address 0.
- Execution runs for at most `maxCycles` steps.
- **Halt:** when the `d` field of the fetched instruction equals `0xFFFFFFFF`, execution
  stops immediately without performing the write. The cycle is not counted.
- **UART out (`0xFFFFFFFA`):** writes are captured into the simulator's output buffer;
  reads return 0.
- **UART out-ready (`0xFFFFFFFB`):** reads return 1 (output is always ready); writes are ignored.
- **UART in (`0xFFFFFFFC`):** reads consume the next byte from the simulator's input
  buffer, returning 0 on EOF; writes are ignored.
- **UART in-ready (`0xFFFFFFFD`):** reads return 1 if a byte is buffered, 0 otherwise;
  writes are ignored.
- **Uninitialized reads** return 0.
- The returned `IntMap` contains only words that were written during execution (plus the
  initial load), so absent entries are implicitly 0.

### 6.2 External Simulator

A Rust-based simulator is provided in `sim/sim.rs` (compiled binary: `sim/sim`). It
implements the same OISC-32 semantics and is used by the `assertSimMemExt` tests. To
enable these tests, set the environment variable `ULQSIM` to the path of the compiled
binary:

```sh
ULQSIM=./sim/sim cabal test
```

If `ULQSIM` is unset, external-simulator tests are skipped.

---

## 7. Example Programs and Library

The runtime library lives in [lib/](lib/):

- [`lib/core.s`](lib/core.s) — runtime data cells (`zero`, `neg1`, `one`, `tmp1`, `sp`, `ra`,
  …), the boot trampoline at address 0, and macros for arithmetic, comparison, branches
  (unsigned and signed), indirect load/store (`ld`/`st`), subroutine call/return, stack,
  bitwise (`not` inline; `and`/`or`/`xor`/`shl`/`shr`/`sar` wrappers), division wrappers
  (`div`/`mod`/`divmod`/`idiv`/`imod`/`idivmod`), and I/O.
- [`lib/stack.s`](lib/stack.s) — STC data and return stacks (`dstk`/`rstk`), generic
  `push`/`pop`/`peek` macros over any pointer cell, Forth-style stack words
  (`dup`/`drop`/`swap`/`over`/`rot`), and the `enter`/`rets` calling discipline. See §7.1.
- [`lib/arith.s`](lib/arith.s) — `udivmod` and `idivmod` subroutines: 32-iteration binary
  long-division with O(1) instruction count regardless of input magnitude.
- [`lib/bits.s`](lib/bits.s) — bitwise subroutines (`lband`, `lbor`, `lbxor`) and shift
  subroutines (`lshl`, `lshr`, `lsar`): 32-iteration bit loops. `not` is not a subroutine —
  it expands to a single ULQ instruction (`neg1 - x`).
- [`lib/putc.s`](lib/putc.s) — `putc` leaf subroutine: send one byte from `pchr` to the UART.
- [`lib/getc.s`](lib/getc.s) — `getc` leaf subroutine: blocking read of one byte into `pchr`.
- [`lib/puts.s`](lib/puts.s) — `puts` non-leaf subroutine: send a null-terminated string at `pptr`.
- [`lib/itoa.s`](lib/itoa.s) — `itoa` non-leaf subroutine: convert `pmv` into the shared digit buffer.
- [`lib/putdigs.s`](lib/putdigs.s) — `putdigs` non-leaf subroutine: emit the digit buffer in MSB-first order, ending in newline.
- [`lib/char.s`](lib/char.s) — character-classification macros: `is_digit`, `is_hex`, `is_ws`, `to_upper`.
- [`lib/hex.s`](lib/hex.s) — `puthex32` (emit 8 hex digits) and `gethex_word` (parse a hex word from `linebuf`).
- [`lib/line.s`](lib/line.s) — line-buffered UART input: `readline`, `skip_ws`, `peek_ch`, `get_ch`.
- [`lib/subs.s`](lib/subs.s) — pulls in `putc`, `itoa`, `puts`, `mul`, `arith`, `bits` leaf routines.

Annotated demonstration programs live in [demos/](demos/), each one starting with
`%include "../lib/core.s"`:

| File | Topic |
|------|-------|
| [01_complement.s](demos/01_complement.s) | Negate and move-via-double-negate |
| [02_branches.s](demos/02_branches.s) | `ble`/`bge`/`bgt`/`blt`/`beq`/`bne` macros |
| [03_arith.s](demos/03_arith.s) | Add, multiply by repeated addition, decimal output |
| [04_leafcall.s](demos/04_leafcall.s) | The negative-return-address call/return trick |
| [05_indirect.s](demos/05_indirect.s) | Pointer load and store via self-modifying code |
| [06_stack.s](demos/06_stack.s) | Stack push/pop using `sp` plus indirection |
| [07_rpn.s](demos/07_rpn.s) | A whitespace-tokenised RPN calculator on UART |
| [08_stc.s](demos/08_stc.s) | STC: `call`/`enter`/`rets`, generic `push`/`pop` with dstk |
| [09_rpn_stc.s](demos/09_rpn_stc.s) | RPN calculator rewritten in STC style; inline literals |
| [10_fib.s](demos/10_fib.s) | Recursive Fibonacci using the data stack as a save area |
| [11_bubblesort.s](demos/11_bubblesort.s) | Bubble sort with pointer arithmetic (indirect load/store) |
| [12_monitor.s](demos/12_monitor.s) | Interactive machine-language monitor (hex/decimal dump, disasm, load, write, string, fill, copy, test, sum, run) with prefix-abbreviated word commands over UART |
| [13_protolisp.s](demos/13_protolisp.s) | A small symbolic Lisp interpreter: tagged-pointer cons cells, interned symbols, a recursive-descent reader, and a McCarthy-style `eval`/`apply` REPL over UART |
| [lisp/lisp.s](lisp/lisp.s) | The Lisp extended with an immediate signed `fixnum` type (`+ - * / mod = <`) and a two-semispace stop-and-copy (Cheney) garbage collector in place of the bump-only heap. Split across modules in the top-level `lisp/` directory |

For the patterns these demos illustrate — and how to compose them into larger programs
without spaghetti — see the **[ISA Programming Manual](ISA.md)**.

### 7.1 Subroutine-Threaded Code

[lib/stack.s](lib/stack.s) layers a strict subroutine-threaded-code (STC) discipline on top
of [lib/core.s](lib/core.s). The design rule is uniform: **each entry in a word's body
is exactly one ulq instruction that performs a leaf call** to another word. Parent words
save their own return address to a software return stack on entry, restore it on exit,
and the data stack carries argument and result values.

**Memory layout** (two independent stacks, both configurable):
- Data stack (`dstk`): pointer at address `0x25`, top `0x10FFF` by default, grows downward into `0x10000..0x10FFF` (4 KW).
- Return stack (`rstk`): pointer at address `0x26`, top `0x11FFF` by default, grows downward into `0x11000..0x11FFF` (4 KW).

Override either default with `%define DSTACK_TOP`/`%define RSTACK_TOP` *before*
`%include "../lib/stack.s"`. The two defaults are independent — the preprocessor's
`%define` substitution is single-pass, so `RSTACK_TOP` cannot derive its default from
`DSTACK_TOP` via an expression. If you override `DSTACK_TOP`, override `RSTACK_TOP` too if
you want to preserve a specific spatial relationship between the two stacks.

**Macros provided:**

| Macro | Effect | Approx. cost |
|---|---|---|
| `call target` | One-instruction leaf call. Sets `ra` to the address after the embedded data word; branches to `target`. | 4 words instr + 1 word data |
| `enter` | Word prologue: push current `ra` to the return stack. | 3 instructions |
| `rets` | Word epilogue: pop saved `ra`, self-modify-and-jump through it. | 5 instructions |
| `retl` | Leaf-word return: self-modify-and-jump through `ra` without touching rstk. | 2 instructions |

**Stack operations** are generic macros parameterised by the stack-pointer cell.
No stack-specific wrappers exist; the stack name is just a cell holding the current top:

```asm
push dstk, acc          ; push mem[acc] onto the data stack
pop  dstk, result       ; pop data stack into mem[result]
peek dstk, tmp          ; copy top of data stack to mem[tmp], no pop
push dstk, [42]         ; push the literal 42 (litpool cell, no inline jump needed)
push rstk, ra           ; (done internally by enter)
pop  rstk, ra           ; (done internally by rets)
```

Any named cell or litpool literal works as the value argument; any pointer cell works as
the stack argument, so the same code pattern generalises to an arbitrary number of stacks.

**Forth-style stack words** (in `lib/stack.s`, generic over the stack-pointer cell):

| Macro | Stack effect | Cost |
|---|---|---|
| `dup  stk` | `( a -- a a )` | 7 instructions (peek + push) |
| `drop stk` | `( a -- )` | 1 instruction (inc stk) |
| `swap stk` | `( a b -- b a )` | 12 instructions (pop + pop + push + push) |
| `over stk` | `( a b -- a b a )` | 7 instructions (addr-compute + `ld` + push) |
| `rot  stk` | `( a b c -- b c a )` | 18 instructions (3 pops + 3 pushes) |

These macros share dedicated scratch cells `stk_t0`, `stk_t1`, `stk_t2` (at addresses
`0x38..0x3A`, claimed by `lib/stack.s` from the reserved scratch region) and never touch
`tmp1`/`tmp2`/`tmps`, so they are safe to interleave with other macros.

**Call/return contract:**

A `call` writes the address one past its embedded data word into `ra` and branches to
the target. A word that intends to make further calls must execute `enter` *immediately*
to spill `ra` to the return stack before subsequent calls clobber it; it must execute
`rets` as its last action to restore `ra` and jump back to the caller. Truly leaf words
(no internal calls) may use `retl` instead.

**Important:** any macro that internally calls a library subroutine (`mul`, `print`,
`uart_put` via `putc`, …) overwrites `ra`. Words that use such macros are non-leaf and
must use `enter`/`rets` even if they contain no explicit `call` instructions.

**Example:**

```asm
%include "../lib/core.s"
%include "../lib/stack.s"

.org 0x38
a:   .word 0
sum: .word 0

.org 0x80
main:
    push dstk, [5]
    push dstk, [7]
    call add_word
    call print_word
    halt

add_word:                ; ( a b -- a+b ), leaf
    pop  dstk, a
    pop  dstk, sum       ; borrow sum as b here
    add  sum, a, sum
    push dstk, sum
    retl

print_word:              ; ( n -- ), non-leaf: print clobbers ra
    enter
    pop  dstk, a
    print a
    rets

%include "../lib/subs.s"
```

See [demos/08_stc.s](demos/08_stc.s) for the full runnable version.

### 7.2 Pointer Arithmetic and Indirect Access

ulq has no register-indirect addressing; every operand field is a fixed address baked
into the instruction word. To read or write through a pointer (e.g. `arr[i]`), patch the
relevant field of a *trampoline* instruction at runtime, then execute it. This is the
same self-modification technique used by `push`/`pop` internally.

**Indirect load** (`val = mem[ptr]`):
```asm
ld+1, ptr, zero     ; patch A field: mem[ld+1] = mem[ptr]
ld: val, 0, zero    ; val = mem[patched address]
```

**Indirect store** (`mem[ptr] = val`):
```asm
st, ptr, zero       ; patch D field: mem[st] = mem[ptr]
st: 0, val, zero    ; mem[patched address] = mem[val]
```

**Array element access** — compute the element address first, then patch:
```asm
; val_a = arr[j]
add idx, [arr], j       ; idx = base_address_of_arr + value_of_j
ld_j+1, idx, zero       ; patch A field with computed address
ld_j: val_a, 0, zero    ; val_a = mem[arr + j]
```

`[arr]` is a litpool cell holding the *value* of the label `arr` (i.e. the base address).
`j` is a cell whose *value* is the current index. `add` computes their sum into `idx`.

See [demos/05_indirect.s](demos/05_indirect.s) for the basic idiom and
[demos/11_bubblesort.s](demos/11_bubblesort.s) for a realistic application.

### 7.3 A Symbolic Lisp Interpreter

[demos/13_protolisp.s](demos/13_protolisp.s) is a self-contained McCarthy-style Lisp built
entirely from the primitives above — STC words, the data stack as a recursion save
area, indirect load/store, and UART line input. It is the largest single composition
of the toolchain's idioms and a useful worked example of a heap-allocating,
recursively-evaluating program.

**Everything is symbolic.** The only object types are the *symbol*, the *cons cell*,
and *nil* (the empty list). There are no numbers or other types. This keeps the reader
trivial (no number parsing) and lets `eval` stay close to the textbook
`eval`/`apply` pair.

**Tagged-pointer object model.** Each object is one 32-bit word:

| Object | Encoding | Test |
|---|---|---|
| `nil` | `0` | `bz x` |
| symbol | address of its interned, null-terminated name in `SYMARENA` (high bit clear) | otherwise |
| cons | (address of a 2-word `[car,cdr]` cell) `\| 0x80000000` | `bge x, sign_bias` (unsigned ≥ `0x80000000`) |

The cons tag is exactly `sign_bias` (`0x80000000`), so tagging is `add`/`sub` against
that runtime cell and the cons test reuses the unsigned `bge`. Symbols are *interned*
(one copy per name), so `eq` is a single-word identity comparison — no string compare
at runtime.

**Heap layout** (a 1-megaword address space; reads of untouched cells return 0, so no
zero-fill is emitted):
- `SYMLIST` at `0x3000` — array of interned symbol addresses.
- `SYMARENA` at `0x4000` — byte-per-word storage for symbol names.
- data/return stacks at `0x40000..0x7FFFF` — 128 KW each (the evaluator recurses deeply).
- cons heap at `0x80000..0xFFFFF` — half a megaword (262144 two-word cells), occupying
  the top half of memory and bumped upward by `cons`. There is no garbage collector;
  because the heap sits above everything else, growth never corrupts other regions.

**Pipeline.** A recursive-descent reader (`read_expr`/`read_list`/`read_atom`) parses
s-expressions, building cons structure on the heap; `eval`/`apply` (with `evlis`,
`evcond`, `pairlis`, `assoc`) reduce it; and `print_obj` walks the result back out to
the UART, handling proper lists and dotted pairs. Special forms: `quote` (with `'`
shorthand), `atom`, `eq`, `car`, `cdr`, `cons`, `cond`, `lambda`, and `define`. A bare
symbol evaluates to its environment binding if it has one, otherwise to itself, so
unbound symbols act as self-quoting constants. A `;` starts a comment to end of line.

The reader refills its input line on demand (`nextns` skips whitespace, comments, and
line boundaries, calling `readline` again whenever the current line runs out), so a
single top-level expression may span as many input lines as it likes — which makes it
practical to load whole libraries of multi-line `define`s.

```text
(define member (lambda (x l)
  (cond ((atom l) nil)
        ((eq x (car l)) t)
        (t (member x (cdr l))))))   => member
(member 'c '(a b c d))              => t
```

The recursive evaluator keeps every value that must survive a nested `call` on the
data stack (the environment is implicit in `cenv`, saved/restored only by `apply`),
which is the same save-area discipline as [demos/10_fib.s](demos/10_fib.s) scaled up
to a mutually recursive evaluator.

**A library written in the Lisp itself.** [demos/decimal.lisp](demos/decimal.lisp)
implements unsigned decimal arithmetic on top of the interpreter — purely symbolically,
with no use of machine integers. A *digit* is a list of 0–9 tally symbols `i` (its
value is its length: `3` is `(i i i)`, `0` is `()`); a *number* is a list of digits,
most-significant first (`25` is `((i i) (i i i i i))`). Single-digit sums and products
are computed by appending and counting tally lists and splitting at ten; `plus`,
`minus`, and `times` are the schoolbook column algorithms with carry/borrow on top.
Load it and use it by piping the file (then your own expressions) into the interpreter:

```text
$ { cat demos/decimal.lisp; echo "(times '((i)(i i)) '((i)(i i)))"; } | sim demos/build/13_protolisp.bin
...                                  ; (echoes each define's name)
((i) (i i i i) (i i i i))            ; 12 * 12 = 144, most-significant digit first
```

This is what motivates the half-megaword heap: the tally representation allocates
freely and there is no garbage collector, so a session of multiplications needs room.

### 7.4 A Typed Lisp with a Copying Collector

The interpreter in the top-level [lisp/](lisp/) directory is a full rewrite of §7.3 that
keeps the `eval`/`apply` core and the recursive-descent reader but adds two things the
symbolic interpreter lacks: a real **fixnum** type and a genuine **garbage collector**.
Where 13_protolisp grows its heap forever (fine for a one-shot session, fatal for a
long-running one), it allocates into one of two semispaces and reclaims dead cells by
copying the live ones to the other half when the active half fills.

It is split across modules, all `%include`d by the entry file [lisp/lisp.s](lisp/lisp.s):
`data.s` (state, constants, the GC root block), `types.s` (the tag scheme as
predicate/constructor macros, so the four object kinds are defined in one place),
`repl.s` (entry + read/eval/print loop), `symbols.s` (interning), `gc.s` (the allocator
and collector), `primitives.s` (cons-cell access), `evaluator.s` (the evaluator, special forms,
and fixnum arithmetic), `reader.s`, `printer.s`, and `strings.s`. The `lisp.s` header
documents the calling conventions and the GC-safety invariants that hold across these
modules. Assemble it with `cd lisp && make` (or `ulqas lisp/lisp.s -o lisp.bin`).

**The type set.** Every Lisp object is one 32-bit tagged word. The tags are chosen so
the cheap tests of 13_protolisp survive unchanged and only cons cells are ever relocated:

| Kind | Encoding | Range | Test |
| --- | --- | --- | --- |
| `nil` | `0` | `0` | `bz x` |
| symbol | interned name address | `[0x4000, 0x3FFFFFFF]` | falls through |
| fixnum | `(value & 0x3FFFFFFF) \| 0x40000000` | `[0x40000000, 0x7FFFFFFF]` | `fixtag <= x < sign_bias` |
| cons | `cell_addr \| 0x80000000` | `>= 0x80000000` | `bge x, sign_bias` |

A fixnum carries a 30-bit two's-complement payload (bit 29 is the sign), giving the range
`-2^29 .. 2^29-1`. Arithmetic (`+ - * / mod`) is modulo 2^30 and wraps as two's
complement; `/` truncates toward zero and `mod` takes the sign of the dividend. `=` and
`<` return `t`/`nil`, with `<` a signed comparison. A token like `-5` reads as a negative
literal, but a lone `-` is the subtraction operator. Because equal fixnums are identical
words, `eq` and `atom` need no special cases, and symbols are still just interned
addresses (so `t`/`nil` keep working as before).

Internally the operators sign-extend the 30-bit payload to a full machine word before
computing, then re-mask to 30 bits: `+`/`-` work directly on the low bits, `/`/`mod` use
the host's signed `idiv`/`imod`, `<` uses a signed branch, and `*` multiplies the operand
*magnitudes* and reapplies the sign. The underlying `lmul` ([lib/arith.s](lib/arith.s)) is
a binary shift-and-add loop (≈32 iterations regardless of operand size), not repeated
addition, so multiplication is cheap even for large factors — which is what makes the
fixed-point arithmetic in the Mandelbrot demo below feasible.

**Memory map.** The low cells, symbol table, and stacks are unchanged; the old single
heap (`0x80000..0xFFFFF`) is split into two equal semispaces:

| Region | Use |
| --- | --- |
| `0x80000..0xBFFFF` | semispace 0 |
| `0xC0000..0xFFFFF` | semispace 1 |

`SEMISIZE` is `0x40000` words (131072 two-word cells per half) and is overridable at
assembly time (`-DSEMISIZE=...`) — the test suite shrinks it to make the collector fire
cheaply. At any moment one half is live (the *fromspace*); the other is the reserve
(*tospace*). The data stack and return stack are enlarged to 128 KW each so the deeply
recursive evaluator has room.

**Stop-and-copy collection (Cheney's algorithm).** `cons` is the only allocator and the
only place a collection can start. It is reached only from contexts where every live
object is reachable from the **root set**, which is exactly (a) a contiguous block of
object-holding interpreter cells, scanned in place, and (b) the live region of the data
stack `[dstk+1, DSTACK_TOP]` — every value this interpreter pushes there is a Lisp
object, and the return stack holds only return addresses, so it is skipped. A collection:

1. Aim the allocation/scan pointers at the empty tospace.
2. `forward` every root: immediates (nil/symbol/fixnum) pass through untouched; a cons is
   copied to tospace the first time it is seen, and its old car slot is overwritten with
   a forwarding pointer (a "broken heart") so later references return the existing copy.
   "Already forwarded" is detected by the old car pointing into the tospace range — no
   dedicated tag bit is needed, because before a flip all live conses point into fromspace.
3. Cheney-scan the freshly copied cells, forwarding each car and cdr, until the scan
   cursor catches the allocation pointer.
4. Swap the roles of from/tospace so future allocation continues in the space just filled.

The collector uses no recursion (the scan is the iterative Cheney loop), which suits the
OISC-32 target. The **root invariant** is the load-bearing correctness property: at every
`cons` call site, all live objects are reachable from the root cells or the data stack, so
the callers in this interpreter always stash their live values on `dstk` before calling
`cons` (and read them back afterward, since `arg1`/`arg2` are themselves roots and may be
relocated by a collection triggered inside that very `cons`).

```text
$ printf '(define sq (lambda (x) (* x x)))\n(sq 99)\n' | sim lisp/build/lisp.bin
sq
9801
```

**Output and the Mandelbrot demo.** Alongside the structural primitives the evaluator adds
port primitives `(putc N)` and `(getc)`: `(putc N)` writes the low byte of fixnum `N` to the
UART and returns `nil`; `(getc)` blocks on stdin and returns the byte as a fixnum (0 on
EOF). With them (and a tiny `(define begin (lambda (a b) b))` to sequence
side effects) the interpreter can draw to the terminal. [lisp/mandelbrot.lisp](lisp/mandelbrot.lisp)
renders the Mandelbrot set as ASCII art using fixed-point arithmetic (a scale of `S=4096`,
so a "real" number `r` is stored as the fixnum `round(r·S)`): escape-time iteration with
`maxiter` steps, mapping the final count to a shading character. Run it with `cd lisp &&
make mandelbrot` (or `cat lisp/mandelbrot.lisp | sim lisp/build/lisp.bin`). It is slow —
fixed-point math in an interpreted Lisp on a one-instruction machine costs roughly ten
seconds per row — but it produces a recognizable cardioid-and-bulb image.

**Errors.** A runtime error -- a non-number passed to arithmetic, applying a non-function,
or a heap that is full even after a collection -- funnels through a single `raise` routine.
It prints a one-line message (`ERR: not a number`, `ERR: not a function`, `ERR: heap
exhausted`) and then unwinds non-locally back to the REPL, resetting both the data and
return stacks to empty. The half-finished computation is abandoned (no partial result is
printed) but the global environment, symbol table, and input position survive, so the
session simply continues with the next form. Resetting the data stack also clears the
abandoned computation's GC roots; for the heap-exhausted case that means the next
allocation's collection may reclaim enough to carry on, instead of halting the machine.

**Limitations.** Fixnums are 30-bit signed with wraparound (`-2^29 .. 2^29-1`, no bignums)
and there is no rational or floating-point type, so anything fractional must be done in
fixed point by hand (see the demo). Splitting the heap halves the cells available per cycle
versus 13_protolisp, but the point of the demo is reclamation, not raw capacity.

---

## 8. Notes and Known Limitations

Items originally flagged during documentation, with current status.

**1. `.globl` alias — Fixed.**
`.globl` is now documented in source comments as an alias for `.global`.

**2. Confusing error message for 2-field form — Fixed.**
The error now reads "instructions take 1, 3, or 4 fields (d [, a, b [, n]])".

**3. `%define NAME` value inconsistency — Fixed.**
Bare `%define NAME` (no value) now defaults to `"1"`, matching `-D NAME` at the CLI.

**4. `LkWeak` not treated weakly — Fixed.**
The linker now implements proper weak semantics: weak+weak keeps the first definition
silently; a strong `global` overrides a prior weak definition silently; global+global
with different addresses still errors.

**5. Explicit `sym` offsets only in the parser.**
The `sym NAME lk OFFSET` form in object files is a format-level extension that the
assembler never produces. It is documented in source comments and kept for hand-written
objects or future tooling; no code change was needed.

**6. `showOct` dead code — Fixed.**
The dead `showOct` function (which showed hex despite its name) has been removed.

**7. Mutual macro recursion — Not an issue.**
`expandMacros` correctly accumulates the `expanding` set through nested calls, so both
direct (A→A) and mutual (A→B→A) recursion produce a clean error.

**8. Opaque error in `%ifeq`/`%ifneq` — Fixed.**
When `evalExpr` fails inside a conditional directive, the error message now appends
"(note: assembly labels are not available in %ifeq/%ifneq)".

**9. `sectionWords` discards relocations — Documented.**
`sectionWords` intentionally returns pre-relocation placeholder values. This is now
stated in its Haddock comment. Callers needing resolved values must go through the
linker.

**10. No section base flags for non-`text` sections — Fixed.**
`ulqld` now accepts `--NAME=ADDR` for any section name, not just `--text=ADDR`.

**11. `%ifndef` absent — Fixed.**
`%ifndef NAME` is now supported, assembling its block when `NAME` is not defined.

**12. Bare leading-zero octal in `--text=` — Fixed.**
`parseAddr` no longer treats a bare leading zero as octal. Use `0o` for octal, matching
assembly expression syntax. (`0x` and `0X` for hex, `0o` and `0O` for octal; otherwise decimal.)

**13. No explicit instruction keyword (open question).**
Because the `d` field occupies the syntactic mnemonic slot, the grammar distinguishes
instructions from raw-word emission by comma count alone. A keyword prefix (e.g. `op`)
would make this unambiguous but break existing source files. Left as a design question.
