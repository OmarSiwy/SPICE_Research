#!/usr/bin/env python3
"""What the card's kernels walk, from the planes trial.diff dumps (`trial=dump:<round>`): rows.py <dump folder>.
Entries, pieces and groups of both held products, their longest piece, runs of neighbours; the matrix's rows; the pull lists."""
import sys
import numpy as np

d = sys.argv[1]
read = lambda name, kind: np.fromfile(f"{d}/{name}", kind)
n, rows, lanes, entries, used, count, in_use, live, matrix_rows, slots = read("sizes", "u4")
print(f"unknowns {n}, rows of x {rows}, matrix rows {matrix_rows}, entries {entries}, steps {live} of {lanes}, inverses {count}, in use {in_use:b}, applications {used}")
groups = read("groups", "u4").reshape(-1, 2)
piece = np.dtype([("from", "u4"), ("to", "u4"), ("row", "u4"), ("count", "u2"), ("upper", "u2")])
spread = lambda name, a: print(f"  {name}: sum {a.sum()}, mean {a.mean():.1f}, median {np.median(a):.0f}, 99% {np.percentile(a, 99):.0f}, 99.9% {np.percentile(a, 99.9):.0f}, longest {a.max()}")
for at, way in enumerate(("down", "up")):
    cuts, pieces, others = read(way + "_groups", "u4"), read(way + "_pieces", piece), read(way + "_others", "u2")
    for index in range(count):
        g = cuts[groups[index][at]:groups[index + 1][at] + 1]
        p = pieces[g[0]:g[-1]]
        size = (p["to"] - p["from"]).astype("i8")
        longest = np.maximum.reduceat(size, g[:-1] - g[0])
        firsts = np.flatnonzero(p["count"])
        row = np.add.reduceat(size, firsts)
        col = (p["upper"].astype("u4").repeat(size) << 16) + others[p["from"][0]:p["to"][-1]]
        runs = np.flatnonzero(np.diff(col.astype("i8")) != 1).size + 1
        print(f"{way} {index}{' in use' if in_use >> index & 1 else ''}: {size.sum()} entries, {len(p)} pieces, {len(g) - 1} groups, {len(row)} rows, {size.sum() / runs:.2f} entries a run of neighbours")
        spread("a piece", size); spread("a row", row); spread("a group's longest piece", longest)
        by = np.sort(row)[::-1]
        print("  entries in the longest 100, 1000, 10000 rows:", by[:100].sum(), by[:1000].sum(), by[:10000].sum(), "; groups whose longest piece is over 64, 128, 256, 512:", *[(longest > k).sum() for k in (64, 128, 256, 512)])
starts = read("entry_starts", "u4")
spread("a matrix row", np.diff(starts[:n + 1]).astype("i8")); spread("a source part's row", np.diff(starts[n:]).astype("i8"))
for k, name in enumerate(("currents", "charges", "G", "C")): spread("pulls of " + name, np.diff(read(f"starts{k}", "u4")).astype("i8"))
