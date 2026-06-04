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
MKROM ?= ../tools/mkrom.sh
ROM_BOOT := ../rom/boot.s
MAXCYCLES ?= 2000000

BUILD   := build
SOURCES := $(sort $(wildcard 0*.s) $(wildcard 1*.s))
BINS    := $(SOURCES:%.s=$(BUILD)/%.bin)
ROMS    := $(SOURCES:%.s=$(BUILD)/rom-%.bin)
NAMES   := $(basename $(SOURCES))
LIB_CORE := ../lib/core.s
LIB_STC  := ../lib/core.s ../lib/stc.s
LIB_ALL  := $(wildcard ../lib/*.s)

.PHONY: all run run_rpn run_rpn_stc run_monitor run_lisp run_lisp_decimal tools clean help $(NAMES)

# Default build produces bootable ROM images (boot stub + payload).
all: $(ROMS)

# Payload: a flat image assembled to run at RAM_BASE.
$(BUILD)/%.bin: %.s $(LIB_CORE) | $(BUILD)
	$(ULQAS) $< -o $@

# ROM image: boot stub + payload, via the mkrom wrapper.
$(BUILD)/rom-%.bin: $(BUILD)/%.bin $(ROM_BOOT) | $(BUILD)
	ULQAS='$(ULQAS)' sh $(MKROM) $< $@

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

$(BUILD)/13_protolisp.bin: 13_protolisp.s $(LIB_ALL) | $(BUILD)
	$(ULQAS) 13_protolisp.s -o $@

$(BUILD):
	mkdir -p $(BUILD)

$(NAMES): %: $(BUILD)/rom-%.bin
	@echo "=== $@ ==="
	@$(SIM) $(BUILD)/rom-$*.bin --maxcycles $(MAXCYCLES) --dump

run: $(ROMS)
	@for b in $(ROMS); do \
	    echo "=== $$b ==="; \
	    $(SIM) $$b --maxcycles $(MAXCYCLES) --dump; \
	    echo; \
	done

run_rpn: $(BUILD)/rom-07_rpn.bin
	$(SIM) $(BUILD)/rom-07_rpn.bin

run_rpn_stc: $(BUILD)/rom-09_rpn_stc.bin
	$(SIM) $(BUILD)/rom-09_rpn_stc.bin

run_monitor: $(BUILD)/rom-12_monitor.bin
	$(SIM) $(BUILD)/rom-12_monitor.bin

run_lisp: $(BUILD)/rom-13_protolisp.bin
	$(SIM) $(BUILD)/rom-13_protolisp.bin

# Load the symbolic decimal-arithmetic library, then read from the terminal.
run_lisp_decimal: $(BUILD)/rom-13_protolisp.bin
	cat decimal.lisp - | $(SIM) $(BUILD)/rom-13_protolisp.bin

tools:
	cd .. && cabal build ulqas
	$(MAKE) -C ../sim

clean:
	rm -rf $(BUILD)

help:
	@echo "Targets: all (default), run, run_rpn, run_rpn_stc, run_monitor, run_lisp, run_lisp_decimal, <demo-name>, tools, clean"
	@echo "Note:    the typed Lisp now lives in the top-level lisp/ directory (cd ../lisp && make)"
	@echo "Demos:   $(NAMES)"
	@echo "Debug:   SIM='$(SIM) --trace --trace-limit 200' make 07_rpn"
