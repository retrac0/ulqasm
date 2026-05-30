#!/bin/sh
# Concatenate harness + prelude + tests and pipe into the Lisp interpreter.
set -e
DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
SIM=${SIM:-$DIR/../sim/sim}
BIN=${1:-$DIR/build/lisp.bin}
out=$(cat "$DIR/harness.lisp" "$DIR/prelude.lisp" "$DIR/tests.lisp" | "$SIM" "$BIN")
printf '%s\n' "$out"
last=$(printf '%s\n' "$out" | tail -n 1)
test "$last" = "0" || { echo "tests.lisp: expected final line 0, got: $last" >&2; exit 1; }
printf '%s\n' "$out" | grep -q '^(fail ' && { echo "tests.lisp: assertion failures present" >&2; exit 1; }
exit 0
