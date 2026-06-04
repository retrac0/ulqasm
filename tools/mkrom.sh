#!/bin/sh
# mkrom.sh -- wrap a RAM payload image into a bootable ROM image.
#
# Usage: mkrom.sh <payload.bin> <out-rom.bin>
#
# The payload is a flat binary assembled to run at RAM_BASE (0x40000000); its
# words begin at RAM_BASE (the `zero: .word 0,0,0,main` trampoline). This script
# assembles rom/boot.s with the payload's word count baked in (-DPAYLOAD_LEN),
# pads the boot stub to PAYLOAD_SRC words, and appends the payload. At reset the
# boot stub copies the payload into RAM and jumps to RAM_BASE.
#
# Tool/path overrides (env): ULQAS (assembler), BOOT_S (boot source).
set -eu

PAYLOAD_SRC=4096        # ROM word offset where the payload image begins (0x1000)

payload="${1:?usage: mkrom.sh <payload.bin> <out-rom.bin>}"
out="${2:?usage: mkrom.sh <payload.bin> <out-rom.bin>}"

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/.." && pwd)
ULQAS="${ULQAS:-$(cd "$root" && cabal -v0 list-bin ulqas)}"
BOOT_S="${BOOT_S:-$root/rom/boot.s}"

payload_bytes=$(wc -c < "$payload")
if [ $((payload_bytes % 4)) -ne 0 ]; then
    echo "mkrom: $payload is not a whole number of 32-bit words" >&2
    exit 1
fi
payload_words=$((payload_bytes / 4))

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

"$ULQAS" -DPAYLOAD_LEN="$payload_words" "$BOOT_S" -o "$tmp/boot.bin"

boot_bytes=$(wc -c < "$tmp/boot.bin")
boot_words=$((boot_bytes / 4))
if [ "$boot_words" -gt "$PAYLOAD_SRC" ]; then
    echo "mkrom: boot stub is $boot_words words; exceeds PAYLOAD_SRC=$PAYLOAD_SRC" >&2
    exit 1
fi

# ROM = boot stub, zero-padded to PAYLOAD_SRC words, followed by the payload.
pad_bytes=$((PAYLOAD_SRC * 4))
{
    cat "$tmp/boot.bin"
    # zero-fill from end-of-boot to PAYLOAD_SRC
    head -c $((pad_bytes - boot_bytes)) /dev/zero
    cat "$payload"
} > "$out"

echo "mkrom: $out  (boot ${boot_words}w, payload ${payload_words}w @ ROM word 0x$(printf '%x' "$PAYLOAD_SRC"))" >&2
