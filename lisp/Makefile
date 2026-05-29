# Makefile for the modular Lisp interpreter (lisp.s + its %included modules).
#
# Targets:
#   make            assemble lisp.s into build/lisp.bin
#   make run        assemble and start the REPL in the simulator
#   make clean      remove build/
#
# Tool paths are discovered automatically. Override on the command line:
#   make ULQAS=/path/to/ulqas SIM=/path/to/sim

ULQAS ?= $(shell cd .. && cabal -v0 list-bin ulqas)
SIM   ?= ../sim/sim

BUILD   := build
# The interpreter is split across these modules, all %included by lisp.s, plus
# the shared runtime library in ../lib.
MODULES := $(wildcard *.s)
LIB_ALL := $(wildcard ../lib/*.s)

.PHONY: all run mandelbrot clean help

all: $(BUILD)/lisp.bin

$(BUILD)/lisp.bin: $(MODULES) $(LIB_ALL) | $(BUILD)
	$(ULQAS) lisp.s -o $@

$(BUILD):
	mkdir -p $(BUILD)

run: $(BUILD)/lisp.bin
	$(SIM) $(BUILD)/lisp.bin

# Render the Mandelbrot set (takes a while -- it is fixed-point math in an
# interpreted Lisp on a simulated one-instruction machine).
mandelbrot: $(BUILD)/lisp.bin
	cat mandelbrot.lisp | $(SIM) $(BUILD)/lisp.bin

clean:
	rm -rf $(BUILD)

help:
	@echo "Targets: all (default), run, mandelbrot, clean"
	@echo "Assemble lisp.s (which %includes data/repl/symbols/gc/primitives/eval/reader/printer/strings)"
