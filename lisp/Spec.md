# Lisp interpreter language specification

This document describes the language accepted by the typed Lisp interpreter
(`lisp.s` and its modules): a McCarthy-style Lisp with lexical closures, fixnums,
and a copying garbage collector, oriented toward an R7RS *small language* fixnum
subset.

Programs are fed on standard input (UART); each top-level form is read,
evaluated, and printed on its own line. There is no file loader and no module
system. The test bootstrap (`run-tests.sh`) concatenates `harness.lisp`,
`prelude.lisp`, and `tests.lisp`; the bare REPL does **not** load the prelude.

## Lexical syntax

Input is a sequence of **s-expressions** separated by whitespace.

| Construct | Meaning |
|-----------|---------|
| `(e …)` | list (proper or improper) |
| `(a . b)` | dotted pair (improper list) |
| `'e` | shorthand for `(quote e)` |
| `()` | empty list, read as `nil` |
| `#t`, `#f` | boolean literals (both read as symbols; see below) |
| `sym` | symbol |
| `123`, `-5` | fixnum literal (decimal) |
| `; …` | comment to end of line |
| `#; e` | discarded (comment) s-expression |

**Whitespace** is space and newline.

**Symbols** are non-empty sequences of characters that are not whitespace and
not `(`, `)`, `'`, `;`, or `.` (when used as a token delimiter). The token
`nil` is read as the empty list. A lone `-` is the subtraction symbol, not a
number.

**Numbers** are optional `-` followed by digits. No floats, radix prefixes, or
`+` sign.

**Limits:** token length ≤ **127**; input line ≤ **255** characters (excluding
newline). Reader errors **halt** the program.

## Data types

Every value is one of four kinds, represented as a single 32-bit tagged word:

| Type | Description |
|------|-------------|
| **nil** | Empty list; also used as false in tests |
| **symbol** | Interned name; permanent |
| **fixnum** | Immediate signed integer |
| **cons** | Heap pair; collected by copying GC |

There are no strings, characters, vectors, or numeric tower beyond fixnums.

### Booleans and `#f`

The reader accepts `#t` and `#f`. **`#f` reads as `nil`** (same object). In
tests, **`t`** (bound to itself) is true and **`nil`** is false. This differs
from R7RS, where `#f` and `'()` are distinct.

### Fixnum range and arithmetic

Fixnums hold a **30-bit signed** payload: **−2²⁹ … 2²⁹−1**. `+`, `-`, and `*`
wrap modulo 2³⁰. `/` truncates toward zero; `mod` and `remainder` follow the
dividend sign; **`modulo`** adjusts toward the divisor sign (see tests for
negative cases). Variadic `+`, `-`, `*`, `/` (empty `+` => 0, empty `*` => 1).

Passing a non-fixnum to a numeric primitive is a runtime error.

## Evaluation

Evaluation uses **lexical closures**: `(lambda env params body)` captures `env`
at definition time. Unbound variables are **errors** (not self-evaluating).

### Combination forms

`(op arg …)` — if `op` is a special form, it is handled specially; otherwise
`op` is evaluated, arguments are evaluated left-to-right, and **apply** runs.

## Special forms

| Form | Semantics |
|------|-----------|
| `(quote e)` | Unevaluated `e` |
| `(if test con alt)` | Short-circuit conditional |
| `(begin e …)` | Sequence; value of last form |
| `(cond (test expr) … (else expr))` | First true test wins; **`else`** supported |
| `(and e …)` | Short-circuit; `(and)` → `#t` |
| `(or e …)` | Short-circuit; `(or)` → `#f` |
| `(case key ((datum …) expr) … (else expr))` | `eq?` dispatch on datum lists |
| `(let ((var init) …) body …)` | Parallel bindings |
| `(let* ((var init) …) body …)` | Sequential bindings |
| `(letrec ((var init) …) body …)` | Recursive bindings |
| `(set! var expr)` | Mutate binding in current env |
| `(lambda params body)` | Closure; **`params` may be a single rest symbol** |
| `(define name expr)` | Top-level or internal binding |
| `(define (f x …) body …)` | Function shorthand |
| `(list e …)` | Evaluate args left-to-right, build list |
| `(lambda x body)` | Rest param: `x` receives all arguments as a list |

## Primitives (strict unless noted)

### List / type

| Form | Result |
|------|--------|
| `(atom e)` | `t` if not a cons |
| `(pair? e)` | `t` if cons |
| `(null? e)` | `t` if nil |
| `(list? e)` | `t` if proper list (host walk) |
| `(car e)` / `(cdr e)` | Error if not a pair |
| `(cons a b)` | New pair |
| `(set-cdr! pair val)` | Mutate cdr; returns `val` |
| `(eq a b)` / `(eqv? a b)` | Identity (`eqv?` alias for fixnums) |
| `(not e)` | Boolean not |

### Numbers

| Form | Notes |
|------|-------|
| `(+ z …)`, `(* z …)`, `(- z …)`, `(/ z …)` | Variadic fixnum folds |
| `(= a b)`, comparisons | Fixnums only |
| `(mod a b)`, `(remainder a b)`, `(modulo a b)` | |
| `(quotient a b)` | Alias of `/` |
| `(zero? n)`, `(number? x)`, `(integer? x)`, `(exact-integer? x)` | Fixnum predicates |

### I/O

| Form | Meaning |
|------|---------|
| `(putc n)` | Emit byte; return `nil` |
| `(getc)` | Read byte as fixnum |

## Function application

1. Evaluate operator and arguments.
2. Require `(lambda env params body)` (or rest-param variant).
3. **pairlis** binds parameters; rest symbol binds the argument list.
4. Evaluate body in extended lexical environment.

Arity is checked for fixed parameter lists; too many or too few arguments error.

## Prelude (test bootstrap only)

`prelude.lisp` defines `list?`, `length`, `append`, `reverse`, `memq`, `assq`,
`member`, `assoc`, `list-tail`, `list-ref`, `list-copy`, `make-list`, `abs`,
`max`, `min`, parity and sign predicates, `boolean?`, `symbol?`, `map`,
`for-each`, folds, etc. These are **not** loaded by the bare REPL.

## Testing

```sh
make -C lisp test          # harness + prelude + tests.lisp
make -C lisp test-core     # harness + tests (no prelude)
cabal test                 # includes lisp-typed group
```

The suite prints `(ok name)` / `(fail …)` lines and ends with `0` on success.

## R7RS conformance matrix (fixnum subset)

| Area | Status | Notes |
|------|--------|-------|
| 4.1 Primitives | **partial** | quote, if, lambda, apply; no strings/vectors |
| 4.2 Derived | **partial** | let/let*/letrec, set!, begin, cond, and/or, case; `fluid-let`, `guard`/`signal`; no do, macros |
| 5 Definitions | **partial** | define + internal define in bodies |
| 6.1 Equivalence | **partial** | eq/eqv/equal? (prelude); `#f`/`'()` divergence |
| 6.2 Numbers | **partial** | Fixnums only; binary arithmetic |
| 6.3 Booleans | **partial** | not, boolean? |
| 6.4 Lists | **partial** | list, list?, set-cdr!, prelude helpers |
| 6.5 Symbols | **partial** | symbol?, atom |
| Numeric tower | **omitted** | |
| Strings/chars/vectors | **omitted** | |
| Macros/quasiquote | **omitted** | |
| Modules | **omitted** | |

## Intentional divergences

| R7RS | This interpreter |
|------|------------------|
| `#f` distinct from `'()` | `#f` reads as `nil` |
| Full numeric tower | Fixnums only, 30-bit wrap |
| Variadic `+`, `-`, `*` | Supported (fixnums) |
| `eqv?` on generic types | Aliased to `eq` for supported types |
| Standard `(scheme base)` | No imports |

## Errors

Runtime errors print `ERR: …` and optional `at:` backtraces, then return to the
REPL without printing a value. Reader errors halt.

## Memory

Stop-and-copy GC over cons cells (~131K cells per semispace by default). Symbols
and fixnums are immediate.

## Further reading

- `tests.lisp` — R7RS-oriented self-check suite
- `harness.lisp` — `equal?`, `assert`, section markers
- `meta_eval.lisp` — metacircular demo
- `lisp.s` — memory map and root set
