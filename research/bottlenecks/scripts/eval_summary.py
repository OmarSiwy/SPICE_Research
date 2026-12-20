#!/usr/bin/env python3
"""Median over runs of eval_bench's rows: its TSV (several runs appended)
in; per element count and path, the median of the runs' medians and their
range, in ns per element, out. Usage: python3 -I eval_summary.py TSV"""
import collections
import statistics
import sys

rows = collections.defaultdict(list)
head = ""
for line in open(sys.argv[1], encoding="utf-8"):
    if line.startswith("#"):
        head = line.strip()
        continue
    fields = line.rstrip("\n").split("\t")
    if len(fields) != 6:
        continue
    _, count, label, median, _, _ = fields
    rows[(int(count), label)].append(float(median))
print(head)
for (count, label), values in sorted(rows.items()):
    print(f"{count}\t{label}\t{statistics.median(values):.1f}\t{min(values):.1f}-{max(values):.1f}")
