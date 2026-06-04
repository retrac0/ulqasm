# Makefile for the modular Lisp interpreter (lisp.s + its %included modules).
#
# Targets:
#   make            assemble lisp.s into build/lisp.bin
#   make run        assemble, load the prelude, and start the REPL in the simulator
#   make test       run the self-checking tests/*.lisp suites
#   make meta-eval  run the metacircular evaluator demo
#   make mandelbrot  render the Mandelbrot ASCII demo
#   make hanoi       print Tower of Hanoi moves (5 disks)
#   make prng        LCG sample histogram (16 bins)
#   make clean      remove build/
#
# Tool paths are discovered automatically. Override on the command line:
#   make ULQAS=/path/to/ulqas SIM=/path/to/sim

ULQAS ?= $(shell cd .. && cabal -v0 list-bin ulqas)
SIM   ?= ../sim/sim

# The asm reader handles only the bootstrap subset (lists, symbols, fixnums,
# quote, comments); rich syntax (strings, #\ chars, #x hex, dotted pairs) is read
# by the Lisp reader in reader.lisp. Entry points that feed rich syntax prepend
# the bootstrap libraries (loaded under the asm reader) followed by
# (use-lisp-reader), which flips the REPL to the Lisp reader for the rest of the
# stream. $(LISP_READER) is that shell preamble; demos written in the bootstrap
# subset (e.g. mandelbrot.lisp) do not need it.
LISP_BOOT   := prelude.lisp reader.lisp printer.lisp
LISP_READER  = cat $(LISP_BOOT); echo '(use-lisp-reader)';

DEBUG_FLAGS :=
SAFE_FLAGS  := -DLISP_SAFE=1

BUILD   := build
# The interpreter is split across these modules, all %included by lisp.s, plus
# the shared runtime library in ../lib.
MODULES := $(wildcard *.s)
LIB_ALL := $(wildcard ../lib/*.s)
SUITES  := $(wildcard tests/*.lisp)
# Builtin-only smoke subset (no prelude): primitives, control flow, tail calls.
CORE_SUITES := harness.lisp tests/core.lisp tests/control.lisp tests/tail.lisp tests/zz_results.lisp

.PHONY: all run mandelbrot hanoi prng chess chess-demo test test-core meta-eval metacircular metacircular-demo metacircular-decimal debug edge-cases safe clean help

all: $(BUILD)/lisp.bin

$(BUILD)/lisp.bin: $(MODULES) $(LIB_ALL) | $(BUILD)
	$(ULQAS) $(DEBUG_FLAGS) lisp.s -o $@

$(BUILD)/lisp-debug.bin: $(MODULES) $(LIB_ALL) | $(BUILD)
	$(ULQAS) -DLISP_DEBUG=1 $(SAFE_FLAGS) lisp.s -o $@

$(BUILD)/lisp-safe.bin: $(MODULES) $(LIB_ALL) | $(BUILD)
	$(ULQAS) $(SAFE_FLAGS) lisp.s -o $@

$(BUILD):
	mkdir -p $(BUILD)

# Interactive REPL with the prelude preloaded. `cat prelude.lisp -` streams the
# library forms first (their defined names echo once at startup), then forwards
# the terminal's stdin so the session stays interactive.
run: $(BUILD)/lisp.bin $(LISP_BOOT)
	{ $(LISP_READER) cat; } | $(SIM) $(BUILD)/lisp.bin

# Render the Mandelbrot set (takes a while -- it is fixed-point math in an
# interpreted Lisp on a simulated one-instruction machine).
mandelbrot: $(BUILD)/lisp.bin
	cat mandelbrot.lisp | $(SIM) $(BUILD)/lisp.bin

hanoi: $(BUILD)/lisp.bin $(LISP_BOOT)
	{ $(LISP_READER) cat hanoi.lisp; } | $(SIM) $(BUILD)/lisp.bin

prng: $(BUILD)/lisp.bin $(LISP_BOOT)
	{ $(LISP_READER) cat prng.lisp; } | $(SIM) $(BUILD)/lisp.bin

# Minimax chess. `chess` loads the engine library and then forwards your
# terminal to the REPL, so you can play: (new-game), (move "e2e4"),
# (engine-move 3), ...  `chess-demo` is the non-interactive showcase: two
# tactics puzzles then a short self-play opening.  Slow either way -- it is
# alpha-beta search in an interpreted Lisp on a simulated one-instruction machine.
chess: $(BUILD)/lisp.bin $(LISP_BOOT)
	{ $(LISP_READER) cat chess.lisp; cat; } | $(SIM) $(BUILD)/lisp.bin

chess-demo: $(BUILD)/lisp.bin $(LISP_BOOT)
	{ $(LISP_READER) cat chess.lisp; echo '(demo)'; } | $(SIM) $(BUILD)/lisp.bin

# Self-checking suite: harness + prelude + every tests/*.lisp (last line is the
# failure count, which must be 0).
test: $(BUILD)/lisp.bin $(SUITES) harness.lisp prelude.lisp reader.lisp printer.lisp
	sh run-tests.sh $(BUILD)/lisp.bin

# Core builtins only (no prelude) -- smoke check for the bare REPL.
test-core: $(BUILD)/lisp.bin
	cat $(CORE_SUITES) | $(SIM) $(BUILD)/lisp.bin

# Metacircular evaluator demo (meval written in Lisp).
meta-eval: $(BUILD)/lisp.bin
	cat meta_eval.lisp | $(SIM) $(BUILD)/lisp.bin

# Classic McCarthy dynamic meta-evaluator with its own getc reader / putc
# printer (symbols and lists only).  `metacircular` loads the program then
# forwards your terminal to ITS read-eval-print loop; `metacircular-demo` is the
# non-interactive showcase (sample object-level forms read by its own reader).
metacircular: $(BUILD)/lisp.bin $(LISP_BOOT)
	{ $(LISP_READER) cat metacircular.lisp; cat; } | $(SIM) $(BUILD)/lisp.bin

metacircular-demo: $(BUILD)/lisp.bin $(LISP_BOOT)
	{ $(LISP_READER) cat metacircular.lisp metacircular-demo.in; } | $(SIM) $(BUILD)/lisp.bin

# Just the decimal-arithmetic exercise (demos/decimal.lisp ported to this meta-eval).
metacircular-decimal: $(BUILD)/lisp.bin $(LISP_BOOT)
	{ $(LISP_READER) cat metacircular.lisp metacircular-decimal.in; cat; } | $(SIM) $(BUILD)/lisp.bin

debug: $(BUILD)/lisp-debug.bin
	@echo "Built $(BUILD)/lisp-debug.bin (-DLISP_DEBUG=1)"

edge-cases: $(BUILD)/lisp-debug.bin
	cat edge_cases.lisp | $(SIM) $(BUILD)/lisp-debug.bin

safe: $(BUILD)/lisp-safe.bin
	@echo "Built $(BUILD)/lisp-safe.bin (-DLISP_SAFE=1)"

clean:
	rm -rf $(BUILD)

help:
	@echo "Targets: all (default), run, test, meta-eval, metacircular, metacircular-demo, metacircular-decimal, mandelbrot, hanoi, prng, chess, debug, edge-cases, safe, clean"
	@echo "Assemble lisp.s (data/repl/symbols/gc/primitives/evaluator/{macros,env,...}/reader/...)"
