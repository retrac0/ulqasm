#!/usr/bin/env python3
"""Aggregate a prof.hist PC histogram by routine, using an ulqdump symbol table.

Usage: prof_syms.py SYMS HIST [TOPN]

SYMS is `ulqdump file.o` output (Symbols section); HIST is "pc count" lines.
Each PC is attributed to the nearest preceding symbol (label).
"""
import re
import sys


def parse_syms(path):
    syms = []
    sym_re = re.compile(r"^\s+(\S+)\s+0x([0-9a-f]+)\s+(\S+)\s+(\S+)\s*$")
    in_syms = False
    for line in open(path):
        if line.startswith("Symbols"):
            in_syms = True
            continue
        if not in_syms:
            continue
        m = sym_re.match(line)
        if m and m.group(3) == "text":
            name = m.group(1)
            if name.startswith("__g"):
                continue  # %gensym internal labels: roll up to real routine
            syms.append((int(m.group(2), 16), name))
    syms.sort()
    return syms


def region_for(syms, pc):
    lo, hi = 0, len(syms)
    while lo < hi:
        mid = (lo + hi) // 2
        if syms[mid][0] <= pc:
            lo = mid + 1
        else:
            hi = mid
    return syms[lo - 1][1] if lo else "<none>"


def main():
    syms = parse_syms(sys.argv[1])
    topn = int(sys.argv[3]) if len(sys.argv) > 3 else 40
    by = {}
    total = 0
    for line in open(sys.argv[2]):
        parts = line.split()
        if len(parts) != 2:
            continue
        pc, cnt = int(parts[0]), int(parts[1])
        total += cnt
        r = region_for(syms, pc)
        by[r] = by.get(r, 0) + cnt
    print(f"total cycles: {total}")
    print(f"  {'routine/label':<22} {'cycles':>14} {'pct':>6}")
    print("  " + "-" * 44)
    for name, cnt in sorted(by.items(), key=lambda kv: -kv[1])[:topn]:
        print(f"  {name:<22} {cnt:>14} {100.0*cnt/total:>5.1f}%")


if __name__ == "__main__":
    main()
