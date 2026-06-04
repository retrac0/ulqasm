# Architecture of the typed Lisp interpreter

This document analyses how a high-level Scheme interpreter is constructed on the
ULQ *one-instruction* machine, and records the calling conventions the evaluator
relies on — especially the proper-tail-call contract. It complements
[Spec.md](Spec.md) (the language the interpreter accepts) and the machine-level
[ISA.md](../ISA.md) / [MANUAL.md](../MANUAL.md).

## 1. Three layers from one instruction

ULQ has exactly one instruction, four address fields `[D, A, B, N]`:

```
mem[D] = mem[A] - mem[B]        (mod 2^32)
if mem[A] <= mem[B]: pc = N      (unsigned compare)
else:                pc = pc + 4
```

No registers, no opcodes, no addressing modes, no immediates. A working Scheme
interpreter is nonetheless reached by stacking three layers, each expressed
purely in terms of the one below it:

1. **The macro ISA** — [../lib/core.s](../lib/core.s). Subtract-and-branch is
   wrapped by assembler macros into a conventional instruction set: `mov`, `add`,
   `sub`, `not`, branches (`beq`/`blt`/`bz`/…, plus signed variants via a
   sign-bias trick), `call`/`retl`, and — crucially, since the machine has *no*
   register-indirect addressing — `ld`/`st`, which fabricate indirection by
   self-modifying the operand field of the following instruction at run time.
   Multiply, divide, and bitwise ops are library subroutines ([../lib/subs.s](../lib/subs.s))
   wrapped by `mul`/`div`/`and`/`shl`/… macros.

2. **The stack discipline** — [../lib/stack.s](../lib/stack.s). `push`/`pop`/`peek`
   over an arbitrary pointer cell, and the subroutine-threaded `enter`/`rets`
   pair that saves/restores the return address on a return stack so calls can
   nest beyond the single `ra` cell.

3. **The interpreter** — `lisp/*.s`, written entirely against layers 1–2. From
   here up it reads like ordinary assembly for a normal machine; the one-
   instruction substrate is invisible.

The point worth drawing out: the macro layer is what makes the interpreter
*feasible*. Each macro is a fixed template of `[D,A,B,N]` words, so "writing the
interpreter" is really "choosing addresses" — but because the templates compose
like a real ISA, ~3000 lines of evaluator can be written without ever thinking
about borrow-and-branch again.

## 2. Object representation

Every Lisp value is one 32-bit tagged word ([types.s](types.s)). The tag scheme
is range-based on the top bits:

| Kind   | Encoding                         | Notes                                |
|--------|----------------------------------|--------------------------------------|
| nil    | `0`                              | also the empty list and false        |
| symbol | `0 < x < 0x40000000`             | address of an interned name; immutable |
| fixnum | `0x40000000 <= x < 0x80000000`   | 30-bit signed payload (`x - fixtag`) |
| cons   | `x >= 0x80000000`                | `cell_addr | 0x80000000`; the only kind the GC moves |

`types.s` is the single edit point for the tag scheme: predicates (`bcons`,
`bfixc`, …) and (de)constructors (`tag_fixnum`, `tag_cons`, …) live there. The
top "11" quadrant (`>= 0xC0000000`) is unused — there is room for a distinct
boolean immediate, but by design none exists: there are no `#t`/`#f` literals,
the canonical truth value `true` is just a self-evaluating interned symbol, and
`nil` is the sole false value (the historical Common Lisp / LISP 1.5 model; see
Spec.md).

## 3. Memory and the GC contract

The heap is two semispaces collected by a stop-and-copy (Cheney) collector
([gc.s](gc.s)). `cons` bump-allocates and triggers a collection on exhaustion.
The collector scans two root sources:

* the **root block** `[roots_lo, roots_end)` in [data.s](data.s) — every cell
  there always holds a valid tagged object (never raw scratch); and
* the **live data stack** `dstk`.

This yields the one discipline every routine must honour:

> **GC-safety / spill rule.** Any live object that must survive a `call cons`,
> `call eval`, `call evlis`, or `call pairlis` (all of which may collect) must be
> either in a root-block cell or spilled onto `dstk`. Raw scratch cells outside
> the root block are *not* scanned.

`data.s` is split accordingly: the root block (genv, denv, cenv, arg1/arg2, rv,
ex, rst, opp, …) versus raw locals (reader/printer/GC scratch, counters, flags).
Depth counters (`read_depth`, `print_depth`) live **outside** the root block so
the collector never treats them as object slots.

### Safety helpers ([safety.s](safety.s))

* **`valid_cons_tag`** — before storing cons arguments, verify the untagged
  address lies in `[fromspace, heap_end)`.
* **`check_sym_arena`** — `intern` rejects new symbols when `SYMLIST` or
  `SYMARENA` would overflow.
* **Printer depth** — `print_rec` increments `print_depth` (cap `PRINT_DEPTH_MAX`);
  combined with `PRINT_BUDGET` this bounds cyclic and huge output without growing
  the return stack on list spines (the spine walk in `po_loop` is iterative).
* **Errors** — `read_err` and runtime faults both unwind via `raise` in
  [repl.s](repl.s). Reader failures skip the rest of the current line; the eval
  backtrace stack is cleared at the start of `raise`. With `LISP_SAFE=1`,
  `raise` also prints the `at:` expression stack.

## 4. The evaluator: an explicit-control loop

`eval` ([engine.s](engine.s)) is a subroutine — callers evaluate a subexpression
with `call eval` — but *internally* it is a loop, not a recursion. This is what
makes proper tail calls possible on a finite control stack.

```
eval:                  enter; save caller's cenv; record ex for backtraces
eval_loop:             classify ex (nil / cons / fixnum / symbol) and dispatch
eval_return:           restore cenv; pop backtrace; rets
```

A combination `(op . rst)` dispatches on `op` ([dispatch.s](dispatch.s)) to a
handler. Handlers come in two flavours, and the distinction *is* the tail-call
mechanism:

* **Value handlers** (quote, car, arithmetic, set!, …) compute a result and end
  with `ev_rets`, a macro that simply `jmp eval_return`. One frame in, one
  frame out.
* **Tail handlers** (the chosen `if` branch, the last form of a body/`begin`,
  the matched `cond`/`case`/`when`/`unless` clause body, the last `and`/`or`
  operand, and an **applied lambda body**) do *not* recurse. They set `ex`
  (and `cenv`) to the tail expression and `jmp eval_loop`, reusing the current
  frame. No return-stack growth.

Subexpressions that are *not* in tail position — an `if` test, argument lists,
`let` initialisers, the operator position — are still evaluated with a recursive
`call eval`. Their depth is bounded by the *static* nesting of the program, not
by iteration count, so this recursion is harmless.

`tail_apply` ([apply.s](apply.s)) is the heart of it: given a closure and its
evaluated arguments, it binds the parameters, sets `cenv` to the new environment
and `ex` to the body, and `jmp eval_loop`. Both direct calls (`ev_apply`) and the
`apply` primitive (`ev_applyprim`) funnel through it, so a self-, mutual-, or
`apply`-driven tail call iterates in **constant** control-stack space. A loop of
1,000,000 iterations (see [tests/tail.lisp](tests/tail.lisp)) runs in O(1).

### The cenv invariant

Because tail handlers overwrite `cenv` (a `let` body or a called lambda runs in a
*new* environment) and never restore it, a naive `call eval` would leave `cenv`
pointing at some inner environment. The fix is centralised: **`eval` callee-saves
`cenv`** (push on entry, pop in `eval_return`). Every `call eval` is therefore
environment-transparent, so value handlers need no `cenv` juggling — and tail
handlers are free to clobber it, since the single `eval_return` per frame puts it
back exactly once. (`denv`, the dynamic environment, is restored by the dynamic-
extent forms themselves; see below.)

### Dynamic-extent forms are deliberately non-tail

`fluid-let` ([dynamic.s](dynamic.s)), `guard` ([guard.s](guard.s)), and
`reset`/`shift` ([contin.s](contin.s)) must run cleanup *after* their body
(restore `denv`, pop the handler, restore the reset delimiter). Their bodies are
therefore evaluated with a returning `call eval` (`evbegin`), keeping one
bracketing frame — exactly as `dynamic-wind` does in larger Schemes. A tail call
*through* such a body grows the stack by that one frame; ordinary
`letrec`/named-`let`/recursive loops are unaffected.

## 5. Environments

Three environments, all association lists of `(name . value)`:

* **cenv** — the current lexical environment; a closure captures it at
  definition time (`(lambda env params body)`).
* **genv** — the global environment. `lookup` ([dynamic.s](dynamic.s)) searches
  the dynamic frames, then `cenv`, then falls through to `genv`, so free
  variables and forward / mutually-recursive top-level definitions resolve even
  though a closure only captured an older snapshot of the globals.
* **denv** — a stack of dynamic-binding frames consulted first, used by
  `fluid-let`.

## 6. Module map

| Area            | Files |
|-----------------|-------|
| entry / REPL    | [repl.s](repl.s) |
| memory / GC     | [data.s](data.s), [types.s](types.s), [gc.s](gc.s) |
| reader / printer| [reader.s](reader.s), [printer.s](printer.s) |
| symbols / strings | [symbols.s](symbols.s), [strings.s](strings.s) |
| eval core       | [engine.s](engine.s), [dispatch.s](dispatch.s), [macros.s](macros.s), [apply.s](apply.s) |
| special forms   | [seq.s](seq.s) (quote/if/begin/when/unless), [cond.s](cond.s), [logic.s](logic.s), [bind.s](bind.s) (let/let*/letrec/named-let/set!), [define.s](define.s) |
| primitives      | [primitives.s](primitives.s), [primops.s](primops.s), [num.s](num.s), [io.s](io.s) |
| environments    | [env.s](env.s), [dynamic.s](dynamic.s) |
| control         | [guard.s](guard.s), [contin.s](contin.s) |

The build (`lisp.s`) `%include`s these in dependency order; see its header for
the memory map and the layout guard.
