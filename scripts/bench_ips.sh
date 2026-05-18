#!/usr/bin/env bash
# Estimate OISC simulator throughput (instructions executed per second).
#
# Builds a tiny one-instruction loop, runs the Rust sim until --maxcycles is
# hit, and divides the cycle count by wall time. One simulator "cycle" is one
# OISC instruction (four words fetched and executed).
#
# Usage:
#   ./scripts/bench_ips.sh
#   CYCLES=50000000 TRIALS=5 ./scripts/bench_ips.sh
#
# Environment:
#   ULQAS   path to ulqas assembler (default: cabal list-bin ulqas)
#   SIM     path to sim binary (default: $ROOT/sim/sim)
#   CYCLES  instruction count per trial (default: 10000000)
#   TRIALS  timed runs after one warmup (default: 3)
#   WARMUP  1 to run an untimed warmup first (default: 1)

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/scripts/bench_loop.s"
BIN="${TMPDIR:-/tmp}/ulqasm_bench_loop.bin"

ULQAS="${ULQAS:-$(cd "$ROOT" && cabal -v0 list-bin ulqas 2>/dev/null)}"
SIM="${SIM:-$ROOT/sim/sim}"
CYCLES="${CYCLES:-10000000}"
TRIALS="${TRIALS:-3}"
WARMUP="${WARMUP:-1}"

if [[ ! -x "$SIM" ]]; then
  echo "bench_ips: simulator not found at $SIM (run: make -C $ROOT/sim)" >&2
  exit 1
fi
if [[ -z "$ULQAS" || ! -x "$ULQAS" ]]; then
  echo "bench_ips: ulqas not found (build with: cabal build ulqas)" >&2
  exit 1
fi

"$ULQAS" "$SRC" -o "$BIN" >/dev/null

run_cycles() {
  # sim exits 1 when --maxcycles is reached (expected); ignore that status.
  local sec
  set +e
  if [[ -x /usr/bin/time ]]; then
    sec=$(/usr/bin/time -p "$SIM" "$BIN" --maxcycles "$CYCLES" >/dev/null 2>&1 \
      | awk '/^real / { print $2; exit }')
  else
    TIMEFORMAT='%R'
    sec=$({ time "$SIM" "$BIN" --maxcycles "$CYCLES" >/dev/null; } 2>&1 | tail -n1)
  fi
  set -e
  [[ -n "$sec" ]] || return 1
  printf '%s\n' "$sec"
}

if [[ "$WARMUP" != "0" ]]; then
  "$SIM" "$BIN" --maxcycles "$CYCLES" >/dev/null 2>&1 || true
fi

declare -a samples=()
for ((t = 1; t <= TRIALS; t++)); do
  sec="$(run_cycles)" || {
    echo "bench_ips: failed to measure trial $t" >&2
    exit 1
  }
  samples+=("$sec")
done

# Median wall time (seconds).
sorted="$(printf '%s\n' "${samples[@]}" | sort -n)"
mid=$(( (TRIALS + 1) / 2 ))
median="$(echo "$sorted" | sed -n "${mid}p")"

ips="$(awk -v c="$CYCLES" -v t="$median" 'BEGIN { printf "%.0f", c / t }')"
mips="$(awk -v ips="$ips" 'BEGIN { printf "%.2f", ips / 1e6 }')"

echo "simulator:  $SIM"
echo "cycles:     $CYCLES per trial ($TRIALS trials, median wall ${median}s)"
echo "throughput: $ips instructions/sec (${mips} Mips)"
echo "trials (s): ${samples[*]}"
