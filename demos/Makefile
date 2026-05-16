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

.PHONY: all run tools clean help $(NAMES)

all: $(BINS)

# Every demo depends on lib.s -- re-assemble if either changes.
$(BUILD)/%.bin: %.s lib.s | $(BUILD)
	$(ULQAS) $< -o $@

$(BUILD)/07_rpn.bin: 07_rpn.s lib.s lib_subs.s | $(BUILD)
	$(ULQAS) 07_rpn.s -o $@

$(BUILD):
	mkdir -p $(BUILD)

# `make 03_arith` etc. -- assemble (if needed) and run a single demo.
$(NAMES): %: $(BUILD)/%.bin
	@echo "=== $@ ==="
	@$(SIM) $< --maxcycles $(MAXCYCLES) --dump

run: $(BINS)
	@for b in $(BINS); do \
	    echo "=== $$b ==="; \
	    $(SIM) $$b --maxcycles $(MAXCYCLES) --dump; \
	    echo; \
	done

tools:
	cd .. && cabal build ulqas
	cd ../sim && rustc sim.rs -o sim

clean:
	rm -rf $(BUILD)

help:
	@echo "Targets: all (default), run, <demo-name>, tools, clean"
	@echo "Demos:   $(NAMES)"
	@echo "Debug:   SIM='$(SIM) --trace --trace-limit 200' make 07_rpn"
