#!/usr/bin/env python3
"""The fine tables against programs that share nothing with them but the equations.

    TESTBED_DATA=<own folder> python3 check_fine.py <case> ...

`.fine` is ngspice, its own BSIM4 in C, its trapezoid, taken to a step of zero. Beside it: the testbed's loop on VerA's
BSIM4 with (a) the trapezoid at 1/4 ps, its truncation test off, and (b) c-row, a third-order method of another family, at a fixed 1/4 ps. Distances
at the points of (a) and (b), worst and root mean square, in uV and as a share of ngspice's error at its defaults.
"""
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

import numpy as np

import reference
import sweep

RUNS = {"trapezoid": ["truncation=1e9", "rel=1e-6", "volt=1e-9", "current=1e-15", "charge=1e-17", "most_rounds=2000000"], "c-row": ["ideas=c-row", "fixed=2.5e-13"]}


def one(job):
    case, who = job
    truth = sweep.Truth(case)
    settings = list(RUNS[who])
    if who == "trapezoid":
        settings.append(f"longest_step_scale={.25e-12 / min(10e-12, truth.corners[-1] / 50):.6g}")
    with tempfile.TemporaryDirectory(dir=reference.DATA) as work:
        done = subprocess.run([reference.PROGRAM, "tran", case, f"data={reference.DATA}", f"waveform={work}/w", *settings], capture_output=True, text=True)
        if done.returncode:
            return case, who, done.stderr.strip()
        w = sweep.table(f"{work}/w")
    behind = w[:, 0] - truth.corners[np.searchsorted(truth.corners, w[:, 0] + 1e-17, side="right") - 1]
    rows = (behind > 1e-12) | (behind < 1e-17)           # the first picosecond behind a corner is a start of each method's own
    d = w[rows][:, 1:][:, truth.columns] - reference.read(truth.t, truth.x, truth.corners, w[rows, 0])
    return case, who, (*reference.size(d, w[rows, 0]), truth.open)


records = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "testbed", "cases.json")))
with ThreadPoolExecutor(2) as pool:
    for case, who, r in pool.map(one, [(c, w) for c in sys.argv[1:] for w in RUNS]):
        if isinstance(r, str):
            print(f"{case:18s} {who}: {r}")
            continue
        theirs = records[case]["fine"]["ngspice_mV"]["at its points"]
        print(f"{case:18s} {who:10s} {r[0] * 1e6:9.2f} uV worst {r[1] * 1e6:8.3f} rms: {r[0] / theirs[0] * 1e5:.2f}% and {r[1] / theirs[1] * 1e5:.2f}% of ngspice's error", flush=True)
