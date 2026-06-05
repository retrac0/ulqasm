#!/bin/sh
# Concatenate the harness, the prelude, and every tests/*.lisp suite (in sorted
# order -- zz_results.lisp prints the tally last) and pipe into the interpreter.
# Success = final line "0" (the failure count), no (fail ...) lines, AND the
# expected number of assertions actually ran.
#
# That last check matters: a runtime error raised while evaluating an assertion's
# argument unwinds straight back to the REPL, so the `assert` call never runs and
# the test is neither passed nor failed -- it silently vanishes. (Several real
# bugs once hid this way.) Pinning the pass count turns such a masked regression
# into a hard failure. Bump EXPECTED_PASS when you add or remove assertions.
set -e
EXPECTED_PASS=285
DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
SIM=${SIM:-$DIR/../sim/sim}
BIN=${1:-$DIR/build/lisp.bin}
# The bootstrap libraries load under the asm reader; (use-lisp-reader) then hands
# the rest of the stream (the rich-syntax suites) to the Lisp reader (reader.lisp).
out=$({ cat "$DIR/harness.lisp" "$DIR/prelude.lisp" "$DIR/numerics.lisp" "$DIR/reader.lisp" "$DIR/printer.lisp"; echo '(use-lisp-reader)'; cat "$DIR"/tests/*.lisp; } | "$SIM" "$BIN")
printf '%s\n' "$out"
last=$(printf '%s\n' "$out" | tail -n 1)
test "$last" = "0" || { echo "tests: expected final line 0, got: $last" >&2; exit 1; }
printf '%s\n' "$out" | grep -q '^(fail ' && { echo "tests: assertion failures present" >&2; exit 1; }
pass=$(printf '%s\n' "$out" | sed -n 's/^(results \([0-9]*\) [0-9]*)$/\1/p')
test "$pass" = "$EXPECTED_PASS" || {
  echo "tests: expected $EXPECTED_PASS passing assertions, got '$pass'." >&2
  echo "       A regression may be raising inside an assertion (silently dropping it)," >&2
  echo "       or you added/removed tests -- update EXPECTED_PASS in run-tests.sh." >&2
  exit 1
}
exit 0
