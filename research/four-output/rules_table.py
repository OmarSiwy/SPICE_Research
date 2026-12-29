#!/usr/bin/env python3
"""What `rules.py` found, by circuit and by kind: rules_table.py <tsv> [ours|rule], the run's total error or the rule's own. Ours and ngspice's by today's rule, and the other rules over today's."""
import collections
import math
import sys

WHO = sys.argv[2] if len(sys.argv) > 2 else "ours"
rows = [line.rstrip("\n").split("\t") for line in open(sys.argv[1])][1:]
table = {(r[0], int(r[2]), r[3]): [float(x) for x in r[5:]] for r in rows}
kind = {r[0]: r[1] for r in rows}
RULES = ["lines integral", "cubic 200", "cubic integral", "bend integral"]


def mean(values):
    return math.exp(sum(math.log(v) for v in values) / len(values)) if values else float("nan")


print(f"{'circuit':36} {'steps':>5} {'sure':>8} {'ours':>9} {'ngspice':>9}" + "".join(f"{r:>16}" for r in RULES) + "   (over today's rule)")
kept = collections.defaultdict(list)
for (name, steps, program), v in table.items():
    if program != WHO:
        continue
    sure, today = v[0], v[1]
    other = table.get((name, steps, "ngspice"))
    counts = sure < 0.1 * min(v[1:6])
    ratios = [x / today for x in v[2:6]]
    print(f"{name:36} {steps:5} {sure:8.1e} {today:9.2e} {other[1] if other else float('nan'):9.2e}" + "".join(f"{r:16.3f}" for r in ratios) + ("" if counts else "   not sure enough"))
    if counts:
        kept[kind[name], steps].append(ratios)
print("\nthe geometric mean over kinds, each the mean of its circuits; the worst circuit")
for steps in (50, 100, 200):
    groups = [v for (_, s), v in kept.items() if s == steps]
    print(steps, len(groups), "kinds", *(f"{rule}: {mean([mean([r[at] for r in g]) for g in groups]):.3f} worst {max(r[at] for g in groups for r in g):.3f};" for at, rule in enumerate(RULES)))
    print("   ", *(f"{k} {mean([r[3] for r in v]):.3f}" for (k, s), v in sorted(kept.items()) if s == steps))
print("\nthe bend's integral at 50 steps over today's rule at 100 and at 200")
for name in kind:
    a, b, c = (table.get((name, s, WHO)) for s in (50, 100, 200))
    if a and b and c:
        print(f"{name:36} {a[5] / b[1]:8.3f} {a[5] / c[1]:8.3f}")
