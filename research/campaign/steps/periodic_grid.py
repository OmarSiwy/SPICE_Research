#!/usr/bin/env python3
"""A period's grid taken from one ordinary transient period and frozen (D-P2f), against even steps, at equal error.

    TESTBED_DATA=<own folder> python3 periodic_grid.py <case> [warm periods]

Both through ideas/cA08-ms.cpp, which solves the periodic steady state on the grid it is given. Truth: 6,400 even steps; its
own error is a third of what it moves from 3,200. Errors are read at 2,000 even times along lines, all nodes.
Kill line (the ledger's): under 2x fewer steps at equal waveform error.
"""
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

import numpy as np

import reference
from reference import DATA, PROGRAM, table

case, warm = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "1"


def orbit(settings):
    with tempfile.TemporaryDirectory(dir=DATA) as work:
        out = os.path.join(work, "w")
        done = subprocess.run([PROGRAM, "tran", case, "ideas=cA08-ms", f"data={DATA}", f"warm={warm}", f"waveform={out}", *settings], capture_output=True, text=True)
        if done.returncode:
            return None, done.stderr.strip()
        w = table(out)
    return np.vstack([np.r_[0.0, w[-1, 1:]], w]), json.loads(done.stdout)["notes"]


columns, _, _ = reference.deck(case)
even = [[f"steps={n}"] for n in (100, 200, 400, 800, 1600, 3200, 6400)]
frozen = [["frozen=1", f"thin={k}"] for k in (4, 3, 2, 1)]
with ThreadPoolExecutor(os.cpu_count()) as pool:
    runs = list(pool.map(orbit, even + frozen))
truth = runs[len(even) - 1][0]
at = np.linspace(0, truth[-1, 0], 2001)
true = reference.lines(truth[:, 0], truth[:, 1:][:, columns], at)
print(f"{case}: steps, worst and rms error in mV, rounds in a row of all steps at once, of shooting")
curve = []
for settings, (w, notes) in zip(even + frozen, runs):
    if w is None:
        print(f"  {' '.join(settings):18s} {notes}")
        continue
    worst, rms = reference.size(reference.lines(w[:, 0], w[:, 1:][:, columns], at) - true, at)
    curve.append((settings, len(w) - 1, worst, rms))
    print(f"  {' '.join(settings):18s} {len(w) - 1:5d} steps {worst * 1e3:9.3f} {rms * 1e3:9.4f}   {notes['rounds_in_a_row']:.0f}, {notes['rounds_of_shooting']:.0f}")
flat = [(n, a, b) for s, n, a, b in curve if s[0].startswith("steps") and n < 6400]
for s, n, a, b in curve:
    if s[0] == "frozen=1":
        need = [np.exp(np.interp(-np.log(e), -np.log([f[k] for f in flat]), np.log([f[0] for f in flat]))) for e, k in ((a, 1), (b, 2))]
        print(f"  {' '.join(s)}: even steps need {need[0] / n:.2f}x (worst), {need[1] / n:.2f}x (rms) as many")
