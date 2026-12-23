#!/usr/bin/env python3
"""What probe=<file> of a-timed wrote: the error each held solve left, and the devices it woke otherwise. One file a column of results.

    python3 looked.py <file> ...
"""
import collections
import sys

import numpy as np

for name in sys.argv[1:]:
    rows = np.array([[float(v) for v in line.split()] for line in open(name) if len(line.split()) == 19])
    step, iteration, whole, used, reach, over, node, at, volts, node_v, total, sizes, woke, woke_exact, apart, update, end = rows.T[[0, 1, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18]]
    print(f"{name}: {len(rows)} solves")
    for what, some in (("closing a step", end == 1), ("not, reach over 3", (end == 0) & (reach > 3)), ("not, reach to 3", (end == 0) & (reach <= 3))):
        if not some.any():
            continue
        q = lambda v: "median %.2g, 90%% %.2g, most %.2g" % (np.median(v[some]), np.quantile(v[some], .9), v[some].max())
        worst = collections.Counter(node[some].astype(int)).most_common(4)
        print(f"  {what}: {some.sum()} solves, {(whole[some] == 1).mean():.2f} on a whole factor\n    error, tolerances: {q(over)}; over the reach: {q(over / reach)}\n    error, volts: {q(volts)}; sum over sum of sizes: mean {np.mean(total[some] / np.maximum(sizes[some], 1e-300)):+.2f}"
              f"\n    worst nodes {worst}\n    devices woken {woke[some].sum():.0f}, at the exact point {woke_exact[some].sum():.0f}, by one alone {apart[some].sum():.0f} ({(apart[some] > 0).sum()} solves)")
