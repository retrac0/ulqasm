#!/bin/sh
# Concatenate harness + prelude + tests and pipe into the Lisp interpreter.
set -e
DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
SIM=${SIM:-$DIR/../sim/sim}
BIN=${1:-$DIR/build/lisp.bin}
cat "$DIR/harness.lisp" "$DIR/prelude.lisp" "$DIR/tests.lisp" | "$SIM" "$BIN"
