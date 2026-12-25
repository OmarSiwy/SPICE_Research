#!/usr/bin/env python3
"""Two programs run at the same moved tolerances (logs of long_steps.py): the difference run by run, so that the path falls out.

    python3 paired.py "<a>" "<b>" <log> ...        b less a, in % of ngspice's own error; the standard error from twenty blocks of
                                                  neighbours, since neighbours take like paths

<a>, <b>: a line of long_steps.py without its scale=, "<ideas> [name=value ...]", or its settings alone where both are one program.
A pair: one scale=, both sides. A side that refused or is missing is counted, not hidden.
"""
import json
import statistics as st
import sys

a, b, logs = sys.argv[1], sys.argv[2], sys.argv[3:]
runs = [json.loads(line) for name in logs for line in open(name) if line.startswith("{")]
for case in sorted({r["case"] for r in runs}):
    here = [r for r in runs if r["case"] == case]
    own = next(r["ngspice_error"] for r in here if r["idea"] == "exact")
    got, refused = {a: {}, b: {}}, {}
    for r in here:
        moved = [w for w in r["idea"].split() if w.startswith("scale=")]
        full = [w for w in r["idea"].split() if not w.startswith("scale=")]
        for name in {" ".join(full), " ".join(full[1:])} & set(got):
            if moved and "error" in r:
                got[name][float(moved[0][6:])] = r
            elif moved:
                refused[name] = refused.get(name, 0) + 1
    both = sorted(set(got[a]) & set(got[b]))
    if refused or len(got[a]) != len(got[b]):
        print(f"{case}: runs {len(got[a])} and {len(got[b])}, refused {refused}")
    if len(both) < 40:
        continue
    same = sum((got[a][s]["steps"], got[a][s]["rejected"]) == (got[b][s]["steps"], got[b][s]["rejected"]) for s in both)
    for i, what in ((1, "rms"), (0, "worst")):
        d = [100 * (got[b][s]["error"][i] - got[a][s]["error"][i]) / own[i] for s in both]
        n = len(d) // 20
        blocks = [st.mean(d[k * n:(k + 1) * n]) for k in range(20)]
        print(f"{case} {what:5s} {len(d)} pairs: {st.mean(d):+.3f}% +- {st.stdev(blocks) / 20 ** .5:.3f} (blocks), {st.stdev(d) / len(d) ** .5:.3f} (runs); sizes: median {st.median(map(abs, d)):.4f}, 90% {sorted(map(abs, d))[int(.9 * len(d))]:.2f}; b the worse in {sum(x > 0 for x in d)}; the same steps and rejections in {same}")
