ULQAS = cabal -v0 --project-dir=.. run ulqas --
SIM   = ../sim2 --summary
START = 1000

EXAMPLES = sum fib

.PHONY: all run clean $(EXAMPLES)

all: $(addsuffix .bin, $(EXAMPLES))

%.bin: %.s
	$(ULQAS) $< -o $@

run: $(addsuffix .bin, $(EXAMPLES))
	@for name in $(EXAMPLES); do \
	    echo "=== $$name ==="; \
	    $(SIM) --start $(START) $$name.bin; \
	    echo; \
	done

$(EXAMPLES): %: %.bin
	$(SIM) --start $(START) $<

clean:
	rm -f $(addsuffix .bin, $(EXAMPLES))
