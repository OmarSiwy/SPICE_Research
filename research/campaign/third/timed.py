#!/usr/bin/env python3
"""The loop of candidate A and of settings of it in turn, one core.

    build/timed.sh python3 -I timed.py <repeats> <case>,... "<name=value ...>" ...       TESTBED_DATA=<folder>

Prints each side's median loop in ms, and of each setting the median over A's and the least and largest of the pairs.
"""
import json
import os
import statistics
import subprocess
import sys

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
OPTIONS = os.environ.get("OPTIONS", "").split()             # for both sides, such as factor=held
means = {}
for case in sys.argv[2].split(","):
    took = {s: [] for s in ["", *sys.argv[3:]]}
    for _ in range(int(sys.argv[1])):
        for s in took:
            r = json.loads(subprocess.run([os.path.join(DATA, "build", "testbed"), "tran", case, "data=" + DATA, "ideas=a-timed", *OPTIONS, *s.split()], capture_output=True, text=True, check=True).stdout)
            took[s].append(1e3 * r["notes"]["loop_s"])
    a = took.pop("")
    print(f"{case}: A {statistics.median(a):.1f} ms ({min(a):.1f} to {max(a):.1f})", flush=True)
    for s, t in took.items():
        ratio = statistics.median(t) / statistics.median(a)
        means.setdefault(s, []).append(ratio)
        pairs = [x / y for x, y in zip(t, a)]
        print(f"  {s:44s} {statistics.median(t):8.1f} ms  {ratio:.3f} of A (pairs {min(pairs):.3f} to {max(pairs):.3f})", flush=True)
for s, m in means.items():
    print(f"geometric mean over {len(m)}: {s}: {statistics.geometric_mean(m):.3f}")
