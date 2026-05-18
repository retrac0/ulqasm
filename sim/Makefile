# OISC-32 Rust simulator (sim.rs).
#
#   make          build sim/ with optimizations (opt-level 3)
#   make clean    remove the binary

RUSTC     ?= rustc
RUSTFLAGS ?= -C opt-level=3
TARGET    := sim
SRC       := sim.rs

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRC)
	$(RUSTC) $(RUSTFLAGS) $< -o $@

clean:
	rm -f $(TARGET)
