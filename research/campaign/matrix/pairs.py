#!/usr/bin/env python3
"""Two programs or two settings of candidate A, back to back in many short pairs: the ratio of each pair, and the least of each.

    build/timed.sh python3 pairs.py <pairs> <case>[,<case>] "<program> [name=value ...]" "<program> [name=value ...]" ...

The first side is what the others are measured against. A machine whose speed drifts slows both of a pair; the order turns
from pair to pair. Times are ms: `linear` is all solves with their factors (held_s, exact_s); factor=held unless a side says otherwise, `loop` the whole transient.
"""
import json
import os
import statistics
import subprocess
import sys

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
IDEA = os.environ.get("IDEA", "a-wires")      # or a-timed
CORES = os.environ.get("CORES", "0")          # 0,1 for threads=2
model = next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name"))
print(f"{model}; load {os.getloadavg()[0]:.2f}", flush=True)


def one(case, side):
    program, *settings = side.split()
    done = subprocess.run(["taskset", "-c", CORES, program, "tran", case, f"data={DATA}", f"ideas={IDEA}", *(["factor=held"] if not any(s.startswith("factor=") for s in settings) else []), "profile=1", *settings], capture_output=True, text=True)
    if done.returncode:
        raise SystemExit(done.stderr[-1000:])
    r = json.loads(done.stdout)
    c, n = r["counts"], r["notes"]
    return (1e3 * (n["held_s"] + n["exact_s"]), 1e3 * n["loop_s"], 1e3 * n["held_factor_s"]), (c["steps"], c["rejected"], c["iterations"], c["solves"], c["factors"])


pairs, sides = int(sys.argv[1]), sys.argv[3:]
for case in sys.argv[2].split(","):
    times, counts = {s: [] for s in sides}, {}
    for k in range(pairs):
        for side in sides if k % 2 == 0 else sides[::-1]:
            t, counts[side] = one(case, side)
            times[side].append(t)
    print(case)
    for side in sides:
        ratios = [[a[k] / b[k] for a, b in zip(times[sides[0]], times[side])] for k in (0, 1)]
        q = [statistics.quantiles(r, n=4) for r in ratios]
        name = " ".join([os.path.basename(side.split()[0]), *side.split()[1:]])
        print(f"  {name:44s} linear least {min(t[0] for t in times[side]):6.1f} median {statistics.median(t[0] for t in times[side]):6.1f} (factor {min(t[2] for t in times[side]):5.1f}), loop least {min(t[1] for t in times[side]):6.1f} median {statistics.median(t[1] for t in times[side]):6.1f};"
              f" gain, linear {q[0][1]:.2f} ({q[0][0]:.2f} to {q[0][2]:.2f}), loop {q[1][1]:.2f} ({q[1][0]:.2f} to {q[1][2]:.2f}); steps, rejected, iterations, directions, factors {counts[side]}", flush=True)
print(f"load {os.getloadavg()[0]:.2f}")
