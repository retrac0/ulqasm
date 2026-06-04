# Lisp interpreter language specification

This document describes the language accepted by the typed Lisp interpreter
(`lisp.s` and its modules): a McCarthy-style Lisp with lexical closures, fixnums,
and a copying garbage collector, oriented toward an R7RS *small language* fixnum
subset. It performs **proper tail calls** and supports **delimited
continuations** (`reset`/`shift`). For how it is built on the one-instruction
machine and the evaluator's calling conventions, see
[Architecture.md](Architecture.md).

Programs are fed on standard input (UART); each top-level form is read,
evaluated, and printed on its own line. There is no file loader and no module
system. The test bootstrap (`run-tests.sh`) concatenates `harness.lisp`,
`prelude.lisp`, and the `tests/*.lisp` suites; the bare REPL does **not** load
the prelude.

## Lexical syntax

Input is a sequence of **s-expressions** separated by whitespace.

| Construct | Meaning |
|-----------|---------|
| `(e …)` | list (proper or improper) |
| `(a . b)` | dotted pair (improper list) |
| `'e` | shorthand for `(quote e)` |
| `()` | empty list, read as `nil` |
| `sym` | symbol |
| `123`, `-5` | fixnum literal (decimal) |
| `#x1f`, `#xFF`, `#x-10` | hexadecimal fixnum literal (`#x`/`#X`, optional `-`; digits `0-9a-fA-F`) |
| `#\c` | character literal — reads as the **fixnum** char code (e.g. `#\A` → `65`) |
| `#\space` … | named character: `space` 32, `newline` 10, `tab` 9, `return` 13, `null` 0, `delete` 127, `escape` 27, `backspace` 8, `alarm` 7 |
| `"…"` | string literal — reads as `(quote (c1 c2 …))`, a list of fixnum-chars |
| `; …` | comment to end of line |
| `#; e` | discarded (comment) s-expression |

**Character and string literals are reader sugar only** (the MacLisp model — see
Data types). A character *is* a fixnum, so `#\A` self-evaluates like `65`. A
string *is* a list of fixnum-chars; it reads pre-quoted so it self-evaluates in
operand position (`(display "hi")` works, `(define s "hi")` binds `s` to the
list `(104 105)`). Consequences: a string **prints** as its raw fixnum list (use
`write-string`, below, to emit text); `""` reads as `nil`; a string written
*inside* already-quoted data carries an extra nested `quote`. **String escapes:**
`\n` `\t` `\r` `\0` `\\` `\"` (any other `\x` is the literal `x`). **Limits:** a
string may not span an input line and is capped at 127 chars; an unterminated
string or unknown `#\name` is a (halting) reader error.

**Whitespace** is space and newline.

**Symbols** are non-empty sequences of characters that are not whitespace and
not `(`, `)`, `'`, `;`, or `.` (when used as a token delimiter). The token
`nil` is read as the empty list. A lone `-` is the subtraction symbol, not a
number.

**Numbers** are an optional `-` followed by decimal digits, or a hexadecimal
literal `#x…`/`#X…` (optional `-`, digits `0-9a-fA-F`; e.g. `#xFF` → 255,
`#x-10` → −16). No floats and no `+` sign. `#x` is the only reader radix prefix
(`#b`/`#o`/`#d` are accepted at runtime by `string->number`, not by the reader).

**Limits:** token length ≤ **127**; input line ≤ **255** characters (excluding
newline); at most **4096** interned symbols (`SYMLIST` capacity). Decimal and
Reader errors print `ERR: …` and return to the REPL
(like runtime errors).

## Data types

Every value is one of four kinds, represented as a single 32-bit tagged word
(see [Architecture.md](Architecture.md) §2):

| Type | Description |
|------|-------------|
| **nil** | Empty list; also used as false |
| **symbol** | Interned name; permanent |
| **fixnum** | Immediate signed integer |
| **cons** | Heap pair; collected by copying GC |

There are no *distinct* string, character, vector, or numeric-tower types. As in
early MacLisp, **a character is a fixnum** (its code) and **a string is a list of
fixnum-chars**; the reader provides `#\c` and `"…"` literals as sugar over those
representations (see Lexical syntax), but no separate type is introduced. `getc`/
`putc` are the byte-I/O layer; `write-string` (prelude) emits a fixnum-char list.

### Booleans

There are **no boolean literals** and no boolean type. `nil`/`'()` is the **sole
false value** — everything else (including fixnum `0`) is true. The canonical
truth value is **`true`**, a self-evaluating symbol bound in the global
environment; every predicate (`eq?`, `<`, `pair?`, …) and `(and)` yield it.
There is no `false` atom — write `nil` (or `'()`). The old `#t`/`#f` reader sugar
has been removed: `#t`/`#f` are now reader errors, and the short alias `t` is
retired.

This is the historical **Common Lisp / LISP 1.5** "generalized boolean" model
taken to its minimal conclusion: one named truth constant, no boolean syntax. It
diverges from R7RS, where `#f` and `'()` are distinct objects and only `#f` is
false. (The tag space still has room for a distinct boolean immediate should one
ever be wanted — see Architecture.md §2 — but by design none exists.)

### Fixnum range and arithmetic

Fixnums hold a **30-bit signed** payload: **−2²⁹ … 2²⁹−1**. `+`, `-`, and `*`
wrap modulo 2³⁰. `/` truncates toward zero; `mod` and `remainder` follow the
dividend sign; **`modulo`** adjusts toward the divisor sign (see tests for
negative cases). Variadic `+`, `-`, `*`, `/` (empty `+` => 0, empty `*` => 1).

Passing a non-fixnum to a numeric primitive is a runtime error.

## Evaluation

Evaluation uses **lexical closures**: `(lambda env params body)` captures `env`
at definition time. Unbound variables are **errors** (not self-evaluating).
Lookup searches the dynamic frames, then the lexical environment, then falls
through to the global environment — so free variables and forward /
mutually-recursive top-level definitions resolve.

### Proper tail calls

The evaluator is iterative in tail position (see [Architecture.md](Architecture.md)
§4): a call in tail position reuses the current evaluation frame, so loops
written as tail recursion run in **constant** control-stack space. Tail positions
include the chosen branch of `if`, the last form of a body / `begin`, the matched
`cond` / `case` / `when` / `unless` clause body, the last `and` / `or` operand,
and an applied lambda body (direct or via `apply`). The dynamic-extent forms
(`fluid-let`, `guard`, `reset`/`shift`) keep one bracketing frame so cleanup can
run after their body — a tail call through them is bounded by that single frame.

## Special forms

| Form | Semantics |
|------|-----------|
| `(quote e)` | Unevaluated `e` |
| `(if test con [alt])` | Short-circuit conditional |
| `(begin e …)` | Sequence; value of last form |
| `(when test body …)` | `begin` body when `test` is true, else `nil` |
| `(unless test body …)` | `begin` body when `test` is false, else `nil` |
| `(cond (test body …) … (else body …))` | First true test wins; supports `(test)` and `(test => proc)` |
| `(case key ((datum …) body …) … (else body …))` | `eqv?` dispatch on datum lists |
| `(and e …)` | Short-circuit; `(and)` → `true` |
| `(or e …)` | Short-circuit; `(or)` → `nil` |
| `(let ((var init) …) body …)` | Parallel bindings |
| `(let name ((var init) …) body …)` | Named let — a local tail-recursive loop |
| `(let* ((var init) …) body …)` | Sequential bindings |
| `(letrec ((var init) …) body …)` | Recursive bindings |
| `(set! var expr)` | Mutate binding (lexical, dynamic, or global) |
| `(lambda params body)` | Closure; `params` may be a single rest symbol |
| `(define name expr)` / `(define (f x …) body …)` | Top-level binding |
| `(fluid-let ((var init) …) body …)` | Dynamic (re)binding for the body's extent |
| `(guard (var clause …) body …)` / `(raise obj)` | Exception handling |
| `(reset e)` / `(shift k)` | Delimited continuations |
| `(list e …)` | Evaluate args left-to-right, build list |

## Primitives (strict unless noted)

### List / type

| Form | Result |
|------|--------|
| `(pair? e)` | `#t` if cons |
| `(null? e)` | `#t` if nil |
| `(list? e)` | `#t` if proper list (host walk) |
| `(car e)` / `(cdr e)` | Error if not a pair |
| `(caar e)` … `(cdddr e)` | cxr compositions (assembly primitives): `caar`, `cadr`, `cdar`, `cddr`, `caddr`, `cdddr`, `cadddr` |
| `(cons a b)` | New pair |
| `(set-cdr! pair val)` | Mutate cdr; returns `val` |
| `(eq? a b)` / `(eqv? a b)` | Identity |
| `(not e)` | Boolean not |

### Numbers

| Form | Notes |
|------|-------|
| `(+ z …)`, `(* z …)`, `(- z …)`, `(/ z …)` | Variadic fixnum folds |
| `(= a b)`, `(< …)`, `(> …)`, `(<= …)`, `(>= …)` | Fixnums only |
| `(mod a b)`, `(remainder a b)`, `(modulo a b)`, `(quotient a b)` | |
| `(zero? n)`, `(number? x)`, `(integer? x)`, `(exact-integer? x)` | Fixnum predicates |

### I/O

| Form | Meaning |
|------|---------|
| `(putc n)` | Emit byte; return `nil` |
| `(getc)` | Read byte as fixnum (0 at EOF) |
| `(write e)` / `(display e)` | Print a value |
| `(apply f args)` | Apply (tail position) |
| `(eval e [env])` | Evaluate `e` |

## Prelude (test bootstrap only)

`prelude.lisp` defines, in Lisp:

- **Lists:** `length`, `append` (n-ary), `reverse`, `list-tail`, `list-ref`,
  `list-copy`, `make-list`, `take`, `drop`, `last`, `last-pair`.
- **Search:** `memq`, `memv`, `member`, `assq`, `assv`, `assoc`.
- **Higher-order:** `map`, `for-each`, `fold-left`, `fold-right`, `reduce`,
  `filter`, `remove`, `find`, `any`, `every`, `count`, `append-map`, `flatten`.
  (Predicate/combiner args must be closures — primitives like `+` are
  operator-position only and raise if passed as a value.)
- **Numeric:** `abs`, `max`/`min` (n-ary), `range`, `iota`, parity and sign
  predicates.
- **Predicates:** `list?`, `boolean?`, `symbol?`, and **`equal?`** (structural;
  also in `harness.lisp`, so the prelude is self-contained for `make run`).
- **Text:** `write-string` (emit a fixnum-char list as bytes); `number->string`
  and `string->number` convert between a fixnum and its fixnum-char-list spelling.
  Both take an optional **radix** (base 2–16); `string->number` also honours an
  embedded `#x`/`#b`/`#o`/`#d` prefix (which overrides the radix arg) and returns
  `nil` on malformed input. `number->string` emits lowercase `a`–`f`.

These are **not** loaded by the bare REPL.

## Testing

```sh
make -C lisp test          # harness + prelude + tests/*.lisp suites
make -C lisp test-core     # builtin-only smoke subset (no prelude)
cabal test                 # includes the lisp-typed group
```

The suites live in `lisp/tests/` (one file per feature: `core`, `numbers`,
`lists`, `control`, `forms`, `eval`, `strings`, `library`, `tail`, `errors`).
`harness.lisp` provides `equal?`, `assert`, and pass/fail counters; the run ends
with `(results PASS FAIL)` and a final line of `0` on success. `tests/tail.lisp`
is the proper-tail-call regression suite; `tests/library.lisp` covers the prelude
additions, cxr primitives, hex literals, and number/string conversion.

## R7RS conformance matrix (fixnum subset)

| Area | Status | Notes |
|------|--------|-------|
| 4.1 Primitives | **partial** | quote, if, lambda, apply; no strings/vectors |
| 4.2 Derived | **partial** | let/let*/letrec, named let, set!, begin, cond (incl. `=>`), case, and/or, when, unless; `fluid-let`, `guard`/`raise`; no `do`, no `quasiquote`, no macros |
| 4.3 Macros | **omitted** | no `define-syntax` |
| 5 Definitions | **partial** | top-level define; internal define (`letrec*` semantics) at the head of a body |
| 6.1 Equivalence | **partial** | eq?/eqv?/equal? (equal? in prelude) |
| 6.2 Numbers | **partial** | fixnums only, 30-bit wrap; `#x` hex literals; `number->string`/`string->number` with radix 2–16 (prelude) |
| 6.3 Booleans | **partial** | not, boolean? |
| 6.4 Lists | **partial** | list, list?, set-cdr!, prelude helpers |
| 6.5 Symbols | **partial** | symbol?, pair? |
| Tail calls | **yes** | proper tail calls in all tail positions |
| Strings/chars/vectors | **omitted** | no distinct types; `#\c`/`"…"` are reader sugar over fixnums / fixnum-lists; `number->string`/`string->number` convert fixnums ↔ fixnum-char lists |

## Intentional divergences

| R7RS | This interpreter |
|------|------------------|
| `#t`/`#f` literals; `#f` is the sole false | No boolean literals; `true` is a self-evaluating atom, `nil`/`'()` is the sole false value (Common Lisp model) |
| Full numeric tower | Fixnums only, 30-bit wrap |
| `call/cc` | Delimited continuations only (`reset`/`shift`) |
| `parameterize` / `make-parameter` | `fluid-let` (dynamic variable binding) |
| Standard `(scheme base)` import | No module system |

## Not yet implemented

`do`, `quasiquote`/`unquote`, `define-syntax` (macros), `parameterize`/
`make-parameter`, *distinct* string/character/vector types (only the `#\c`/`"…"`
reader sugar over fixnums exists), and a REPL-loaded prelude.

**Internal `define`** is supported with `letrec*` semantics: a `define` in a
lambda / `let` body binds a name visible to the rest of that body (and, since the
name is pre-bound before its value is evaluated, to its own value — so local
recursive and mutually-recursive procedures work). The binding is spliced into
the current lexical environment in place, so it does not leak out of the body. A
`define` at the head of a body whose value calls a procedure is fine; defining
the same name as an enclosing parameter does not shadow it (the parameter is
already at the head of the frame).

## Errors

Runtime errors print `ERR: …` and (under `LISP_SAFE=1`) an `at:` backtrace, then
return to the REPL without printing a value. Reader errors use the same recovery
path (the rest of the current input line is discarded).

## Memory

Stop-and-copy GC over cons cells. Symbols and fixnums are immediate. See
[Architecture.md](Architecture.md) §3 for the root set and GC-safety rule.

## Further reading

- [Architecture.md](Architecture.md) — construction on the one-instruction machine, evaluator conventions, tail-call contract
- `tests/` — the per-feature self-check suites; `tests/tail.lisp` proves tail calls
- `harness.lisp` — `equal?`, `assert`, counters
- `meta_eval.lisp` — metacircular demo
