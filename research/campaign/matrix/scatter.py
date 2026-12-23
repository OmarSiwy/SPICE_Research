#!/usr/bin/env python3
"""Total errors of many runs of one deck (logs of long_steps.py), by setting: means, scatter, and each group against a chosen one.

    python3 scatter.py <log> [<log> ...] [--against "<settings>"]

A group: the same settings but for the number that was moved, `share` or `scale` (named with it, and `tight` for a tenth of share).
Differences and standard errors in % of ngspice's own error; `kinds`: how many different (steps, rejections) a group took.
"""
import json
import statistics as st
import sys

arguments = sys.argv[1:]
against = arguments.pop(arguments.index("--against") + 1) if "--against" in arguments else None
runs = [json.loads(line) for name in arguments if name != "--against" for line in open(name) if line.startswith("{")]
for case in sorted({r["case"] for r in runs}):
    here = [r for r in runs if r["case"] == case]
    own = next(r["ngspice_error"] for r in here if r["idea"] == "exact")
    groups = {}
    for r in here:
        if r["idea"] == "exact" or "error" not in r:
            continue
        words = r["idea"].split()[1:]
        moved = [w for w in words if w.startswith(("share=", "scale="))]
        name = " ".join(sorted(w for w in words if w not in moved)) + " | " + ",".join(w.split("=")[0] + (" tight" if w.startswith("share") and float(w[6:]) < 5e-6 else "") for w in moved)
        groups.setdefault(name, {})[r["idea"]] = r           # the same run twice counts once
    print(f"{case}: ngspice {own[0]:.5f} worst, {own[1]:.5f} rms")
    for i, what in ((1, "rms"), (0, "worst")):
        v = {k: [r["error"][i] for r in x.values()] for k, x in groups.items()}
        base = v.get(against) or next(iter(v.values()))
        for k, x in sorted(v.items()):
            d, e = st.mean(x) - st.mean(base), (st.variance(x) / len(x) + st.variance(base) / len(base)) ** .5
            kinds = len({(r["steps"], r["rejected"]) for r in groups[k].values()})
            print(f"  {what:5s} {k:52s} {len(x):4d}: {st.mean(x):.5f} sd {100 * st.stdev(x) / own[i]:4.1f}% median {st.median(x):.5f} | {100 * d / own[i]:+.2f}% +- {100 * e / own[i]:.2f} | steps {st.mean([r['steps'] for r in groups[k].values()]):.1f} rejected {st.mean([r['rejected'] for r in groups[k].values()]):.1f}, kinds {kinds}")
