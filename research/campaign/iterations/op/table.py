#!/usr/bin/env python3
"""Iterations of a set of circuits under several settings. `table.py P|D '<name=value ...>' '<...>' ...`"""
import json
import os
import subprocess
import sys

OP = os.path.join(os.environ["TESTBED_DATA"], "build", "op")
SETS = {"P": "chain-3 chain-5 chain-10 chain-20 chain-50 middle-5 middle-20 ring-3 ring-5 ring-9 latch-2 latch-8 regulated-2 regulated-10 regulated-20 feedback-4 feedback-10".split(),
        "B": "resist-1 resist-3 resist-10 resist-20".split(),
        "D": "string-3 string-6 string-12 bridge-1 bridge-3 bridge-6 clamps-4 clamps-16 logdac-8 logdac-16".split()}
settings = [s.split() for s in sys.argv[2:]]
rows, reference = {}, {}
for circuit in SETS[sys.argv[1]]:
    for k, setting in enumerate(settings):
        try:
            done = subprocess.run([OP, circuit, "print=1", *setting], capture_output=True, text=True, timeout=60).stdout
            r = json.loads(done)
        except (subprocess.TimeoutExpired, json.JSONDecodeError):
            r = {"how": "failed", "iterations": 0, "volts": {}}
        if r["how"] in ("plain", "gmin", "source", "transient"):
            first = reference.setdefault(circuit, r["volts"])
            if max(abs(v - first[n]) / (1e-3 * abs(v) + 1e-6) for n, v in r["volts"].items()) > 3:
                r["how"] += "*"                          # another operating point than the first setting's
        rows[circuit, k] = r
print(f"{'':14s}" + "".join(f"{' '.join(s)[-24:]:>26s}" for s in settings))
for circuit in SETS[sys.argv[1]]:
    print(f"{circuit:14s}" + "".join(f"{rows[circuit, k]['iterations']:18d} {rows[circuit, k]['how']:7s}" for k in range(len(settings))))
print(f"{'sum':14s}" + "".join(f"{sum(rows[c, k]['iterations'] for c in SETS[sys.argv[1]]):18d} {sum(rows[c, k]['how'] in ('failed', 'endless') for c in SETS[sys.argv[1]])} failed" for k in range(len(settings))))
