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
   - 3.2 [`%define`](#32-define)
   - 3.3 [`%macro` / `%endm`](#33-macro--endm)
   - 3.4 [Conditional Assembly](#34-conditional-assembly)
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
mem[d] ← mem[a] − mem[b]
if mem[a] > mem[b]:
    pc ← n          (branch taken)
else:
    pc ← pc + 4     (fall through to next instruction)
```

The branch is taken when the result underflows (i.e. when `mem[a] > mem[b]`), which is
equivalent to checking the borrow bit of an unsigned subtraction. This single operation
is enough to implement all arithmetic, logic, and control flow.

**Memory model:**
- Addresses are 32-bit unsigned word indices (0–0xFFFFFFFF).
- Words are 32-bit unsigned values, stored in memory and written as 32-bit integers.
- Uninitialized words read as 0.

**Memory-mapped I/O:**

| Address | Name | Behaviour |
|---------|------|-----------|
| `0xFFFFFFFF` | Halt | Writing to this address stops execution immediately, before the write completes. |
| `0xFFFFFFFA` | UART out | Writing sends a character byte; ignored in the pure Haskell simulator. |
| `0xFFFFFFFB` | UART ready | Read-only; always returns 0 in the pure simulator. |

**Register and instruction conventions:**

OISC-32 has no hardware registers or named opcodes. In practice, programs reserve fixed
memory locations for registers and memory-mapped operation routines. The example programs
in this distribution use the following naming convention (defined via `%define` or labels
in an included header):

- `r0` — always 0 (hardwired by convention)
- `r1`–`r6` — general-purpose
- `r7` — always −1 (hardwired by convention; used for copies and decrements)

Named operations (`and`, `addc`, `sub`, `bt`, `bf`, `halt`, …) are also memory-mapped
routines whose addresses are given by the target platform's standard library. The assembler
assigns no built-in meaning to these names.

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
5. `collectDefines` — extract `%define` directives
6. `filterConditionals` — evaluate `%ifdef` / `%ifeq` / `%ifneq` blocks
7. `substitute` — replace `%define` names with their values
8. `assignAddresses` — address counter and label layout

### 3.1 `%include`

```
%include "path/to/file.s"
```

Inserts the named file's content at this point. The path is resolved relative to the
directory containing the file that contains the `%include` directive. If the file is not
found there, each directory supplied via `-I` is tried in order.

Circular includes (a file including itself, directly or indirectly) are detected and
reported as an error.

### 3.2 `%define`

```
%define NAME VALUE
```

Defines `NAME` as a text substitution. After the `substitute` phase, every occurrence of
`NAME` as a complete word (not a substring of a longer identifier) is replaced with `VALUE`.

- If `VALUE` is omitted, `NAME` is replaced with an empty string.
- `%define` lines are removed from the source before assembly.
- CLI flag `-D NAME=VALUE` defines a symbol from the command line; `-D NAME` (no value)
  defines with value `1`. CLI definitions take priority over in-file definitions.
- `%define` substitution happens *after* conditional assembly, so defines can be used to
  control conditionals.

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
- Direct recursion (a macro expanding itself) is detected and reported as an error.
- Mutual recursion (A expands B which expands A) is **not** detected and will cause a
  stack overflow. See [§8](#8-ambiguities-and-known-issues).

### 3.4 Conditional Assembly

```asm
%ifdef NAME
    ; assembled if NAME is defined (by %define or -D)
%endif

%ifeq EXPR1 EXPR2
    ; assembled if EXPR1 == EXPR2
%endif

%ifneq EXPR1 EXPR2
    ; assembled if EXPR1 != EXPR2
%endif
```

Conditionals may be nested. Every opened block must be closed with `%endif`.

**Important:** `%ifeq` and `%ifneq` evaluate their operands using numeric expressions only.
Assembly labels are not available at this point in the pipeline. Only numeric literals and
values from `%define` / `-D` substitutions are accessible.

There is no `%ifndef` directive. See [§8](#8-ambiguities-and-known-issues) for a workaround.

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
| `INPUT...` | One or more object files to link (required). |

`ADDR` is parsed as: `0xHEX` (hex), `0oOCT` (octal), `0DIG…` (leading-zero octal), or
plain decimal.

**Section layout:**
- Sections are ordered by the first occurrence of each section name across all input files.
- Contributions to the same section from multiple input files are concatenated in
  input-file order.
- The `text` section base is set by `--text`; all other sections default to base address 0.
  If multiple sections are present, bases for non-`text` sections must be managed manually
  (see [§8](#8-ambiguities-and-known-issues)).

**Symbol resolution** (tried in order):
1. Local symbol defined in the same object file.
2. Global (`LkGlobal`) or weak (`LkWeak`) symbol visible across all inputs.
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
- **UART:** writes to `0xFFFFFFFA` are silently discarded; reads from `0xFFFFFFFB` return 0.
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

## 7. Example Programs

Both examples in `examples/` use the following register and instruction conventions (assumed
to be defined in a platform header, not shown here):

- `r0` = 0 (constant zero)
- `r7` = −1 (constant minus-one; used to copy a register by `sub rD, rSrc, r7`, since
  `rSrc − (−1) = rSrc + 1`... actually `and rD, rSrc, r7` uses a bitmask of all-ones)
- `r1`–`r6` — general-purpose
- Named operations: `and`, `addc`, `addi`, `sub`, `subi`, `bt`, `bf`, `halt` — all resolved
  to addresses of memory-mapped operation routines.

Programs start at `.org 0o1000` (word address 512 decimal).

### `examples/sum.s`

Computes the sum 1 + 2 + … + N for N = 20 (expected result: 210 = `0o322`).

```asm
%define N 20

        .org 0o1000

        and  r1, r0, r0 ; r1 = 0 (accumulator)
        and  r2, r0, r0
        addi r2, N      ; r2 = N (loop counter)
        and  r5, r0, r0
        addi r5, 1      ; r5 = 1

loop:   addc r1, r1, r2 ; sum += counter
        subi r2, 1      ; counter--
        sub  r3, r2, r5 ; borrow fires (T=1) when r2 < r5, i.e. r2 == 0
        bt   done       ; T=1 → loop done
        bf   loop       ; T=0 → continue

done:   halt
```

The borrow-based termination idiom: `sub r3, r2, r5` computes `r2 − r5`; the branch fires
when `r2 < r5` (i.e. when `r2` has reached 0 after the decrement).

### `examples/fib.s`

Computes Fibonacci numbers using a sliding-window algorithm. At halt: `r1` = F(10) = 55,
`r2` = F(11) = 89.

```asm
%define COUNT 10

        .org 0o1000

        and  r1, r0, r0 ; r1 = F(0) = 0
        and  r2, r0, r0
        addi r2, 1      ; r2 = F(1) = 1
        and  r3, r0, r0
        addi r3, COUNT  ; r3 = loop counter
        and  r5, r0, r0
        addi r5, 1      ; r5 = 1

loop:   addc r4, r1, r2 ; r4 = F(n-1) + F(n)   (next Fibonacci)
        and  r1, r2, r7 ; r1 = r2               (slide window)
        and  r2, r4, r7 ; r2 = r4               (slide window)
        subi r3, 1      ; r3--
        sub  r4, r3, r5 ; borrow fires when r3 < r5 (r3 == 0)
        bt   done
        bf   loop

done:   halt
```

---

## 8. Ambiguities and Known Issues

The items below are inconsistencies or omissions identified during documentation. They are
recorded here for future attention.

**1. `.globl` alias is undocumented in source comments and examples.**
The assembler accepts both `.global` and `.globl` (Assemble.hs:181, 246, 392, 398), but
`.globl` appears in no comments, examples, or tests. It should either be documented or
removed.

**2. Error message "2-operand form is invalid" is counted from an internal perspective.**
When the user writes `d, a` (two comma-separated fields, which would be `d` as mnemonic
and `a` as the sole operand), the error says "2-operand form is invalid". The count of
"2" includes the mnemonic as the first operand. Users who count "mnemonic" and "operand"
separately will see this as a confusing "the only invalid form has a name that sounds like
it should be valid". A clearer message would be "instructions require 1, 3, or 4 fields".

**3. `%define NAME` with no value silently replaces the name with an empty string.**
In a source file, `%define FOO` (no value) sets FOO to `""`, so every occurrence of `FOO`
is replaced with nothing. At the command line, `-D FOO` (no value) sets FOO to `"1"`.
The two behaviors are inconsistent and the file-level form is easy to misuse.

**4. `LkWeak` symbols are not treated weakly by the linker.**
The object format and parser support `weak` linkage, but the linker places weak symbols
into the same global table as strong (`global`) symbols and reports `LinkDuplicateSymbol`
on collision. True weak semantics (a weak definition is silently overridden by a strong
one) are not implemented.

**5. Explicit `sym` offsets exist only in the object parser, not the assembler.**
The object format allows `sym NAME local 42` (explicit section-relative offset), but the
assembler always emits `sym NAME local` (no offset, implicit current position). The parser
handles the explicit form; the assembler never produces it. This is either an
undocumented extension or dead code.

**6. `showOct` in Link.hs produces hex output.**
The helper `showOct` (Link.hs:406) is named "Oct" but uses `showIntAtBase 16` and prefixes
`0x`. The name is misleading for maintainers, though it does not affect the correctness of
any user-visible output (it is only used in `renderMap`).

**7. Mutual macro recursion is not detected.**
`expandMacros` prevents a macro from directly invoking itself, but does not detect mutual
recursion (macro A expands to a call to B, which expands to a call to A). This will
exhaust the Haskell stack rather than producing a clean error.

**8. `%ifeq` / `%ifneq` cannot reference assembly labels.**
The expressions in `%ifeq EXPR1 EXPR2` are evaluated with an empty label map (Preprocess.hs:416).
Only numeric literals and `%define`-substituted values are available. A user who writes
`%ifeq myLabel 0` will receive an "undefined label" error rather than a meaningful
"labels are not available in conditionals" message.

**9. `sectionWords` silently discards relocation records.**
`sectionWords` (Object.hs:63) returns a list of words, skipping `RecReloc` records. This
means callers get pre-relocation (placeholder) values, not final resolved values. The
function is used in tests; callers that expect resolved addresses will get wrong results.

**10. Linker provides no way to set base addresses for non-`text` sections.**
`ulqld --text=ADDR` sets the base for the `text` section only. All other sections receive
base 0, which overlaps with `text` if `text` also starts at 0. Linking multi-section
programs requires calling `linkObjectFiles` from code with a custom `LinkOptions`.

**11. `%ifndef` is absent.**
There is no `%ifndef` directive. The workaround is `%ifeq NAME 0` if `NAME` is numeric,
or restructuring the conditional.

**12. `--text=` uses C-style leading-zero octal; assembly expressions do not.**
In the linker CLI, `parseAddr` treats a leading `0` (without `x` or `o`) as octal
(e.g. `--text=010` means 8). Assembly source expressions require `0o` for octal. The two
number parsers are inconsistent.

**13. No explicit instruction-versus-data marker in the syntax.**
Because the `d` field occupies the syntactic mnemonic slot, the parser cannot reliably
distinguish an instruction from a raw-word emission without counting commas. Adding an
explicit keyword prefix (e.g. `op d, a, b`) would make the grammar unambiguous and allow
cleaner diagnostics, at the cost of backward compatibility with existing source files.
