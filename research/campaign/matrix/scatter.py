#!/usr/bin/env python3
"""Total errors of many runs of one deck (logs of long_steps.py), today's form against the new one: means, their difference, its error.

    python3 scatter.py <log> [<log> ...]        difference and standard error in % of ngspice's own error
"""
import json
import statistics as st
import sys

runs = [json.loads(line) for name in sys.argv[1:] for line in open(name) if line.startswith("{")]
own = next(r["ngspice_error"] for r in runs if r["idea"] == "exact")
groups = {"today": [], "new": [], "tight": []}
for r in runs:
    if r["idea"] != "exact":
        groups["tight" if "e-6" in r["idea"] else "today" if r["idea"].endswith("=0") else "new"].append(r)
groups = {k: v for k, v in groups.items() if v}
for i, what in enumerate(("worst", "rms")):
    v = {k: [r["error"][i] for r in x] for k, x in groups.items()}
    for k, x in v.items():
        print(f"{what:5s} {k:5s} {len(x):3d} runs: mean {st.mean(x):.5f} sd {st.stdev(x):.5f} least {min(x):.5f} most {max(x):.5f}")
    for p, q in (("new", "today"), ("tight", "today"), ("tight", "new")):
        if p in v and q in v:
            d, e = st.mean(v[p]) - st.mean(v[q]), (st.variance(v[p]) / len(v[p]) + st.variance(v[q]) / len(v[q])) ** .5
            print(f"      {p} - {q}: {100 * d / own[i]:.2f}%, standard error {100 * e / own[i]:.2f}%")
for k, x in groups.items():
    print(k, *(f"{c} {st.mean([r[c] for r in x]):.1f}" for c in ("steps", "rejected", "iterations")))
