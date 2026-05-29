# Makefile for ULQ demo programs.
#
# Targets:
#   make              assemble every demo into build/
#   make run          assemble and run every demo through the simulator
#   make <NAME>       run a single demo  (e.g. `make 03_arith`)
#   make tools        (re)build the assembler and the Rust simulator
#   make clean        remove build/
#
# Tool paths are discovered automatically. Override on the command line if
# needed:  make ULQAS=/path/to/ulqas SIM=/path/to/sim

ULQAS ?= $(shell cd .. && cabal -v0 list-bin ulqas)
SIM   ?= ../sim/sim
MAXCYCLES ?= 50000

BUILD   := build
SOURCES := $(sort $(wildcard 0*.s))
BINS    := $(SOURCES:%.s=$(BUILD)/%.bin)
NAMES   := $(basename $(SOURCES))
LIB_CORE := ../lib/core.s
LIB_STC  := ../lib/core.s ../lib/stc.s
LIB_ALL  := $(wildcard ../lib/*.s)

.PHONY: all run run_rpn run_rpn_stc run_monitor run_lisp run_lisp_decimal run_lisp_typed tools clean help $(NAMES)

all: $(BINS)

$(BUILD)/%.bin: %.s $(LIB_CORE) | $(BUILD)
	$(ULQAS) $< -o $@

$(BUILD)/07_rpn.bin: 07_rpn.s $(LIB_ALL) | $(BUILD)
	$(ULQAS) 07_rpn.s -o $@

$(BUILD)/08_stc.bin: 08_stc.s $(LIB_ALL) | $(BUILD)
	$(ULQAS) 08_stc.s -o $@

$(BUILD)/09_rpn_stc.bin: 09_rpn_stc.s $(LIB_ALL) | $(BUILD)
	$(ULQAS) 09_rpn_stc.s -o $@

$(BUILD)/10_fib.bin: 10_fib.s $(LIB_ALL) | $(BUILD)
	$(ULQAS) 10_fib.s -o $@

$(BUILD)/11_bubblesort.bin: 11_bubblesort.s $(LIB_ALL) | $(BUILD)
	$(ULQAS) 11_bubblesort.s -o $@

$(BUILD)/12_monitor.bin: 12_monitor.s $(LIB_ALL) | $(BUILD)
	$(ULQAS) 12_monitor.s -o $@

$(BUILD)/13_lisp.bin: 13_lisp.s $(LIB_ALL) | $(BUILD)
	$(ULQAS) 13_lisp.s -o $@

$(BUILD)/14_lisp_typed.bin: 14_lisp_typed.s $(LIB_ALL) | $(BUILD)
	$(ULQAS) 14_lisp_typed.s -o $@

$(BUILD):
	mkdir -p $(BUILD)

$(NAMES): %: $(BUILD)/%.bin
	@echo "=== $@ ==="
	@$(SIM) $< --maxcycles $(MAXCYCLES) --dump

run: $(BINS)
	@for b in $(BINS); do \
	    echo "=== $$b ==="; \
	    $(SIM) $$b --maxcycles $(MAXCYCLES) --dump; \
	    echo; \
	done

run_rpn: $(BUILD)/07_rpn.bin
	$(SIM) $(BUILD)/07_rpn.bin

run_rpn_stc: $(BUILD)/09_rpn_stc.bin
	$(SIM) $(BUILD)/09_rpn_stc.bin

run_monitor: $(BUILD)/12_monitor.bin
	$(SIM) $(BUILD)/12_monitor.bin

run_lisp: $(BUILD)/13_lisp.bin
	$(SIM) $(BUILD)/13_lisp.bin

# Load the symbolic decimal-arithmetic library, then read from the terminal.
run_lisp_decimal: $(BUILD)/13_lisp.bin
	cat decimal.lisp - | $(SIM) $(BUILD)/13_lisp.bin

run_lisp_typed: $(BUILD)/14_lisp_typed.bin
	$(SIM) $(BUILD)/14_lisp_typed.bin

tools:
	cd .. && cabal build ulqas
	$(MAKE) -C ../sim

clean:
	rm -rf $(BUILD)

help:
	@echo "Targets: all (default), run, run_rpn, run_rpn_stc, run_monitor, run_lisp, run_lisp_decimal, run_lisp_typed, <demo-name>, tools, clean"
	@echo "Demos:   $(NAMES)"
	@echo "Debug:   SIM='$(SIM) --trace --trace-limit 200' make 07_rpn"
