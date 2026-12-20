#!/usr/bin/env python3
"""Aggregate repeated bench TSVs: the TSV files of several `zig build bench`
runs in (each already the median of five timed runs per region); per case
and region, the median over runs of the region's median, its spread
((max - min) / median over runs), the share of wall, calls and items (which
must agree across runs) out, as a TSV on standard output.

Usage: python3 -I aggregate.py RUN1.tsv RUN2.tsv ...
"""
import statistics
import sys
from collections import defaultdict


def read(path):
    rows = {}
    with open(path, encoding="utf-8") as f:
        header = f.readline().rstrip("\n").split("\t")
        for line in f:
            fields = dict(zip(header, line.rstrip("\n").split("\t")))
            if "case" not in fields or fields.get("case") == "case":
                continue
            rows[(fields["case"], fields["region"])] = fields
    return rows


def main():
    runs = [read(p) for p in sys.argv[1:]]
    if not runs or not runs[0]:
        sys.exit("aggregate: no rows; the capture broke")
    keys = sorted(set().union(*[r.keys() for r in runs]))
    by_case = defaultdict(list)
    for key in keys:
        by_case[key[0]].append(key[1])
    print("case\tregion\tcalls\titems\tmedian_ms\tspread\tshare\tns_per_item\truns")
    for case, regions in by_case.items():
        walls = [float(r[(case, "wall")]["median_ns"]) for r in runs if (case, "wall") in r]
        wall = statistics.median(walls)
        for region in regions:
            present = [r[(case, region)] for r in runs if (case, region) in r]
            medians = [float(p["median_ns"]) for p in present]
            calls = {p["calls"] for p in present}
            items = {p["items"] for p in present}
            if len(calls) > 1 or len(items) > 1:
                sys.exit(f"aggregate: {case} {region}: counts moved between runs: {calls} {items}")
            med = statistics.median(medians)
            spread = (max(medians) - min(medians)) / med if med else 0.0
            item = items.pop()
            per = med / float(item) if item not in ("-", "0") else float("nan")
            print(f"{case}\t{region}\t{calls.pop()}\t{item}\t{med/1e6:.4f}\t{spread:.3f}\t{med/wall:.4f}\t{per:.3f}\t{len(medians)}")


if __name__ == "__main__":
    main()
