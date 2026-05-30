# Lisp interpreter language specification

This document describes the language accepted by the typed Lisp interpreter
(`lisp.s` and its modules). It is a small, McCarthy-style Lisp descended from
the purely symbolic prototype in `demos/13_protolisp.s`, extended with fixnums
and a copying garbage collector.

Programs are fed to the interpreter on standard input (UART); each top-level form
is read, evaluated, and printed on its own line. There is no file loader and no
module system.

## Lexical syntax

Input is a sequence of **s-expressions** separated by whitespace.

| Construct | Meaning |
|-----------|---------|
| `(e …)` | list (proper or improper) |
| `'e` | shorthand for `(quote e)` |
| `()` | empty list, read as `nil` |
| `sym` | symbol (see below) |
| `123`, `-5` | fixnum literal (decimal) |
| `; …` | comment to end of line |

**Whitespace** is space. Newlines separate input lines but also act as
whitespace between forms within a line.

**Symbols** are non-empty sequences of characters that are not whitespace and
not `(`, `)`, `'`, or `;`. Symbol names are case-sensitive. The token `nil` is
read as the empty list, not as a symbol. A lone `-` is the subtraction operator
symbol, not a number.

**Numbers** are optional `-` followed by one or more digits `0`–`9`. There is no
floating-point syntax, no radix prefix, and no `+` sign prefix.

**Limits:** a single token may be at most **127 characters**. An input line may
be at most **255 characters** (excluding the newline). Reader errors on bad
syntax **halt the program** (they do not return to the REPL).

**Not supported in source text:** dotted-pair reader syntax such as `(a . b)`.
Improper lists must be built with `cons`, e.g. `(cons 'a 'b)`.

## Data types

Every value is one of four kinds, represented as a single 32-bit tagged word:

| Type | Description |
|------|-------------|
| **nil** | The empty list; also the false value in tests. Printed as `nil`. |
| **symbol** | Interned name; permanent, never moved by the collector. |
| **fixnum** | Immediate signed integer; no heap allocation. |
| **cons** | A pair `[car, cdr]` in the heap; the only collected type. |

There are no strings, characters, vectors, rationals, or flonums as distinct
types. “Booleans” are the symbols **`t`** (true) and **`nil`** (false).

### Fixnum range and arithmetic

Fixnums hold a **30-bit signed** payload: **−2²⁹ … 2²⁹−1** (−536 870 912 …
536 870 911). Results of `+`, `-`, and `*` are reduced modulo 2³⁰ (two’s
complement wrap). Division and remainder use signed operations on the extended
values:

- `/` truncates toward **zero**.
- `mod` returns the remainder with the **sign of the dividend**.

Passing a non-fixnum to a numeric primitive is a runtime error.

## Evaluation

Evaluation is defined by a metacircular `eval` over a single **current
environment** (an association list).

### Self-evaluating and symbol lookup

| Form | Result |
|------|--------|
| fixnum | itself |
| `(lambda …)` | itself (unevaluated list) |
| `nil` | `nil` |
| symbol | value bound in the current environment, or **the symbol itself** if unbound |

Unbound symbols **self-evaluate** rather than raising an error. Only `t` is
pre-bound at startup (to `t`); all other symbols start unbound.

### Combination forms

`(op arg …)` dispatches on `op`:

- If `op` is a **special form** name, the form is handled specially (arguments
  may be unevaluated).
- Otherwise `op` is evaluated to a function value, arguments are evaluated
  left-to-right into a list, and **apply** is invoked.

### Argument evaluation order

All strict primitives and user applications evaluate arguments **left to
right**. There is no guaranteed order across unrelated subexpressions beyond
what this implies.

## Special forms

Special forms receive unevaluated argument subexpressions (except where noted).

### `(quote e)`

Returns `e` without evaluation. `'e` is equivalent.

### `(lambda (x …) body)`

Returns the list `(lambda (x …) body)` as a function value. **`body` is a
single expression**, not an implicit `begin` sequence. Use `(define begin
(lambda (a b) b))` or nested calls for sequencing.

There is no `lambda` rest argument or optional-parameter syntax.

### `(define name e)`

Evaluates `e`, binds **`name` globally** (in the top-level environment), and
returns **`name`** (the symbol). `define` always extends the global environment;
there is no internal `define` or lexical `define`.

### `(cond (test expr) …)`

Evaluates clauses in order. For the first clause whose **test** evaluates to a
non-`nil` value, evaluates that clause’s **expr** and returns its value. If no
clause matches, returns `nil`. Only the chosen consequent is evaluated.

There is no `else` keyword; use `(t expr)` as the final clause.

## Primitives

All primitives below are **strict** (arguments evaluated first) except the
special forms above.

### List operations

| Form | Result |
|------|--------|
| `(atom e)` | `t` if `e` is nil, a symbol, or a fixnum; `nil` if `e` is a cons |
| `(eq a b)` | `t` if `a` and `b` are the **same object** (identity), else `nil` |
| `(car e)` | car of `e` if `e` is a cons; **`nil` if `e` is an atom** |
| `(cdr e)` | cdr of `e` if `e` is a cons; **`nil` if `e` is an atom** |
| `(cons a b)` | new pair `(a . b)` |

`eq` compares pointer identity. Two equal-looking lists built separately are
**not** `eq`. Two fixnums with the same value **are** `eq`.

### Fixnum arithmetic

| Form | Meaning |
|------|---------|
| `(+ a b)` | sum |
| `(- a b)` | difference |
| `(* a b)` | product |
| `(/ a b)` | quotient; error if `b` is zero |
| `(mod a b)` | remainder; error if `b` is zero |
| `(= a b)` | `t` if equal, else `nil` |
| `(< a b)` | `t` if `a` less than `b`, else `nil` |

Comparisons and arithmetic require both operands to be fixnums.

### Port I/O

| Form | Meaning |
|------|---------|
| `(putc n)` | Emit low byte of fixnum `n` to stdout; return `nil` |
| `(getc)` | Blocking read of one byte from stdin; return its ASCII value as a fixnum (0 on EOF) |

Side-effecting output does not suppress the REPL’s normal printing of the form’s
return value unless you structure the program to avoid extra top-level forms.

## Function application

Application `(f arg …)`:

1. Evaluate `f` to a value `fn`.
2. Evaluate each argument left-to-right.
3. Require `fn` to be a list `(lambda (param …) body)`; otherwise **error**.
4. Bind `param …` to the argument values in an environment formed by pairing
   parameters with arguments and **prepending those bindings onto the global
   environment**.
5. Evaluate `body` in that environment.

Important consequences:

- Closures are **not** lexical in the Scheme sense. Free variables in `body` are
  looked up in an environment that extends the **current global environment** at
  call time, not the environment where the `lambda` was created.
- **Extra arguments** are ignored (pairing stops when the parameter list ends).
- **Too few arguments** leave remaining parameters unbound; lookups fall through
  to the global environment or self-evaluation.
- There is no built-in `apply`, `map`, `eval`, or macro system.

## Top-level REPL

The entry point runs a read–eval–print loop:

1. Skip whitespace and comments; read one expression (refilling input by line).
2. Set the current environment to the global environment.
3. Evaluate the expression.
4. Print the result in **read-ish** form (see Printing), followed by a newline.
5. Repeat until end of input, then halt.

`define` at top level echoes the defined name because the REPL prints the
return value of every form.

## Printing

`print_obj` renders values as follows:

| Value | Printed as |
|-------|------------|
| `nil` | `nil` |
| symbol | its name |
| fixnum | decimal, with `-` prefix if negative |
| cons | `(elem …)` with spaces; improper tails as `(a b . c)` |

There is no string quote syntax in output; symbols print bare.

## Errors

### Runtime errors

Runtime errors print a message to stdout, optionally followed by **`at:`**
lines showing expressions on the evaluation stack (outermost first), then control
returns to the REPL **without printing a result** for the failing form. Both the
data stack and return stack are reset; the global environment and already-read
input state are preserved.

| Message | Cause |
|---------|--------|
| `ERR: not a number` | non-fixnum passed to arithmetic or comparison |
| `ERR: not a function` | apply to a non-`(lambda …)` value |
| `ERR: heap exhausted` | no memory after garbage collection |
| `ERR: stack overflow` | data or return stack exhausted |

After an error, subsequent forms evaluate normally.

### Reader errors

Reader errors print a message and **halt** the interpreter (no recovery):

| Message | Cause |
|---------|--------|
| `ERR: unclosed list` | EOF before closing `)` |
| `ERR: unexpected ')'` | stray `)` |
| `ERR: unexpected end of input` | EOF where a form was required |
| `ERR: empty token` | whitespace-delimited empty token |
| `ERR: token too long` | token exceeds 127 characters |

## Memory and garbage collection

Cons cells are allocated from a **semispace**; when full, a **stop-and-copy**
collector reclaims unreachable conses. Symbols and fixnums are not collected.
Approximately **131 072 cons cells** are usable at once (one semispace of
131 072 two-word cells). Deep recursion consumes separate fixed **data** and
**return** stacks (128 Ki words each by default).

## Major differences from Scheme

This language is intentionally much smaller than R⁵RS/R⁷RS Scheme. The most
important divergences:

| Topic | This interpreter | Typical Scheme |
|-------|------------------|----------------|
| **Numeric tower** | Fixnums only (−2²⁹…2²⁹−1), wrapping arithmetic | Rationals, floats, complex, bignums (implementation-dependent) |
| **True/false** | symbols `t` / `nil`; any non-`nil` is true in `cond` | `#t` / `#f`; often only `#f` is false |
| **Unbound variables** | Self-evaluate | Error (unless interactive top level) |
| **`eq`** | Identity on symbols, fixnums, and cons pointers | Same idea, but Scheme also has `eqv?` / `equal?` |
| **Scoping** | Dynamic extension of **global** env on apply | Lexical closures (`let`, internal `define`, etc.) |
| **`define`** | Top-level only; binds globally; returns symbol | Lexical bindings, internal definitions, `define` syntax for functions |
| **`lambda`** | Single body expression | `begin` body, rest args, `lambda` literals |
| **`cond`** | No `else`; use `(t …)` | `else` keyword |
| **`car` / `cdr` on atoms** | Return `nil` silently | Usually an error |
| **Special forms** | Small fixed set | Adds `if`, `let`, `set!`, `quasiquote`, macros, … |
| **Reader** | `'`, lists, symbols, decimal ints; no `#` dispatch | Vectors, chars, strings, booleans, radixes, `#(…)`, `#\space`, … |
| **Dotted lists in source** | Not readable; use `cons` | `(a . b)` syntax |
| **Strings / chars** | None (names are symbols only) | Distinct string and character types |
| **Port I/O** | `putc`, `getc` | `read`, `write`, ports, formatting |
| **Errors** | Fixed messages; reader errors halt | Standard condition types; often recoverable |
| **Evaluation** | One shared `eval`; no `eval` primitive exposed | `eval`, usually hygienic macros |
| **Arity** | Extra args ignored; missing args leave params unbound | Usually arity checks or rest parameters |
| **Comments** | `;` to end of line | `#;` s-expr comments, block comments in some implementations |
| **Mutability** | No `set!`; environments extended by rebinding cons cells at the front | `set!`, mutable strings/vectors in many implementations |
| **GC model** | Exposed only via `cons` allocation limits | Implementation-defined; usually transparent |

Despite the name “Lisp” and the shared S-expression surface syntax, programs
written for Scheme will not port without addressing scoping, the numeric tower,
error behavior, and the smaller special-form set. The included `meta_eval.lisp`
shows the core that *is* shared with classic McCarthy Lisp: `quote`, `cond`,
`lambda`, association-list environments, and application.

## Built-in names at startup

The following symbols are interned before user code runs and are treated as
special forms or primitives: `quote`, `atom`, `eq`, `car`, `cdr`, `cons`,
`cond`, `lambda`, `define`, `+`, `-`, `*`, `/`, `mod`, `=`, `<`, `putc`, `getc`, plus
constants `t` and `nil`.

All other symbols come from user input or `define`.

## Further reading in this tree

- `tests.lisp` — executable conformance checks for the behaviors above.
- `meta_eval.lisp` — metacircular evaluator demo (subset of the host language).
- `mandelbrot.lisp` — larger example using fixnum math and `putc`.
- `lisp.s` header comment — implementation memory map and GC root set.
