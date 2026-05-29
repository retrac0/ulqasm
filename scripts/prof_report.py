#!/usr/bin/env python3
"""Routine-level profiler report for the ULQ Lisp interpreter.

Usage: prof_report.py LISTING HIST [SRCDIR1 SRCDIR2 ...] [--top N]

Builds an accurate label->flat-address map from `ulqas --list` output (which
prints true flat addresses and the source file:line that emitted each word),
then attributes each PC in HIST to its enclosing routine.

Macro-expanded words are annotated with the macro DEFINITION line (in core.s /
stack.s), not the call site, so we locate each routine by the flat address of
its first *direct* (non-macro) instruction. Routines that are pure macro
expansions (e.g. car/cdr bodies) are anchored by whatever direct instruction
they contain; their few macro-only words roll into the neighbour, which is
fine for hot-spot hunting.
"""
import os
import re
import sys


def find_labels(srcdirs):
    # (basename, line) -> label name, and per-file sorted label lines.
    labels = []  # (basename, line, name)
    label_re = re.compile(r"^([A-Za-z_.][A-Za-z0-9_.]*):")
    seen = set()
    for d in srcdirs:
        for fn in os.listdir(d):
            if not fn.endswith(".s"):
                continue
            path = os.path.join(d, fn)
            for i, line in enumerate(open(path), 1):
                m = label_re.match(line)
                if m:
                    labels.append((fn, i, m.group(1)))
            seen.add(fn)
    return labels


def parse_listing(path):
    # raw[(basename, line)] = min flat addr emitted for that source line.
    row_re = re.compile(
        r"^0x[0-9a-f]+\s+0x([0-9a-f]+)\s+0x[0-9a-f]+\s+(\S+):(\d+)\b"
    )
    raw = {}
    maxaddr = 0
    for line in open(path):
        m = row_re.match(line)
        if not m:
            continue
        addr = int(m.group(1), 16)
        base = m.group(2).split("/")[-1]
        ln = int(m.group(3))
        key = (base, ln)
        if key not in raw or addr < raw[key]:
            raw[key] = addr
        maxaddr = max(maxaddr, addr)
    return raw, maxaddr


def build_label_addrs(labels, raw):
    # Per file, sort labels by line so we can bound each label's line range.
    by_file = {}
    for f, ln, name in labels:
        by_file.setdefault(f, []).append((ln, name))
    for f in by_file:
        by_file[f].sort()

    # Index raw annotations by file -> sorted [(line, addr)].
    raw_by_file = {}
    for (f, ln), addr in raw.items():
        raw_by_file.setdefault(f, []).append((ln, addr))
    for f in raw_by_file:
        raw_by_file[f].sort()

    out = []  # (addr, name)
    for f, lst in by_file.items():
        rows = raw_by_file.get(f, [])
        for idx, (ln, name) in enumerate(lst):
            next_ln = lst[idx + 1][0] if idx + 1 < len(lst) else 1 << 30
            # first direct-instruction addr in [ln, next_ln)
            best = None
            for rl, ra in rows:
                if rl < ln:
                    continue
                if rl >= next_ln:
                    break
                if best is None or ra < best:
                    best = ra
            if best is not None:
                out.append((best, f"{name}"))
    out.sort()
    return out


def region_for(addrs, pc):
    lo, hi = 0, len(addrs)
    while lo < hi:
        mid = (lo + hi) // 2
        if addrs[mid][0] <= pc:
            lo = mid + 1
        else:
            hi = mid
    return addrs[lo - 1][1] if lo else "<none>"


def main():
    args = sys.argv[1:]
    topn = 40
    if "--top" in args:
        i = args.index("--top")
        topn = int(args[i + 1])
        del args[i : i + 2]
    listing, hist = args[0], args[1]
    srcdirs = args[2:] or ["lisp", "lib"]

    labels = find_labels(srcdirs)
    raw, _ = parse_listing(listing)
    addrs = build_label_addrs(labels, raw)

    by = {}
    total = 0
    for line in open(hist):
        p = line.split()
        if len(p) != 2:
            continue
        pc, cnt = int(p[0]), int(p[1])
        total += cnt
        r = region_for(addrs, pc)
        by[r] = by.get(r, 0) + cnt
    print(f"total cycles: {total}")
    print(f"  {'routine':<20} {'cycles':>14} {'pct':>6}")
    print("  " + "-" * 44)
    for name, cnt in sorted(by.items(), key=lambda kv: -kv[1])[:topn]:
        print(f"  {name:<20} {cnt:>14} {100.0 * cnt / total:>5.1f}%")


if __name__ == "__main__":
    main()
