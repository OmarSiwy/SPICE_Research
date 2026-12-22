#!/usr/bin/env python3
"""Where each rung lands past the folds of a Schmitt trigger's sweep, at many densities and supplies of the sweep.
The right branch: the output of a sweep of 6,000 points at the same input, which passes each fold within 0.2 mV."""
import json, os, subprocess
OP = os.path.join(os.environ["TESTBED_DATA"], "build", "op")
rungs = {"device": "ladder=device", "diagonal": "ladder=diagonal", "arc": "arc=1 ladder=device", "transient from last": "ladder=transient from=last"}
total = {k: [0, 0, 0, 0] for k in rungs}
for clamp in ("", "rule=clamp bound=1"):
    for points in list(range(30, 330, 13)):
        for name, options in rungs.items():
            r = json.loads(subprocess.run([OP, "schmitt", f"sweep={points}", *options.split(), *clamp.split()], capture_output=True, text=True).stdout)
            step = 1.2 / points
            # The output flips in the interval that holds the fold, and every point a rung solved is on a rail, not between.
            up, down = r["up"] - .8266, .3762 - r["down"]
            good = r["ladders"] <= 2 and not r["failed"] and -2e-4 <= up <= step + 2e-4 and -2e-4 <= down <= step + 2e-4 and all(v < .1 or v > 1.1 for v in r["landed"])
            t = total[name]; t[0] += 1; t[1] += good; t[2] += r["iterations"]; t[3] = max(t[3], r["most"])
            if name == "arc" and r["without_arc"]: print("arc gave up:", points, clamp)
            if not good and name in ("device", "arc"): print(name, points, clamp, r)
for name, (n, good, its, most) in total.items(): print(f"{name:20s} {good} of {n} sweeps on the right branch at both folds; {its} iterations, {most} at the worst point")
