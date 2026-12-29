#!/usr/bin/env python3
"""All parts at once on the suite's amplifier of 10,000 devices: the instructions and the error of its table (v(out), harmonics 0 to 9 over the largest, against a sixteenth of the step at a hundredth of the tolerances).
Usage: together.py <circuit-spice of trial.patch> <four_amplifier_10000.sp> <perf>    (needs numpy)"""
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

import rules

PERIOD = 1e-8
GROUND = {"FOUR_KEPT": "save", "FOUR_GROUND": "1", "FOUR_CERTIFY": "1"}
body = "\n".join(line for line in open(sys.argv[2]).read().split("\n") if not line.startswith((".tran", ".four", ".end\n", ".options")) and line != ".end")


def run(steps, knobs, options=".options reltol=1e-3 abstol=1e-12 vntol=1e-6\n"):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        with open(f"{folder}/d.cir", "w") as file:
            file.write(f"{body}\n{options}.tran {PERIOD / steps:.12g} 50n 0 {PERIOD / steps:.12g}\n.end\n")
        subprocess.run([sys.argv[3], "stat", "-x,", "-e", "instructions:u", "-o", f"{folder}/n", sys.argv[1], f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, env={**os.environ, **knobs}, check=True)
        names, rows = rules.read_raw(f"{folder}/o.raw")
        count = int(re.search(r"(\d+),+instructions", open(f"{folder}/n").read())[1])
    return rows, count


turns = np.array([0.0])
truth = rules.harmonics(run(3200, GROUND, rules.CAREFUL)[0], PERIOD, "cubic, integral", turns)[:, 1]
coarse = rules.harmonics(run(1600, GROUND, rules.CAREFUL)[0], PERIOD, "cubic, integral", turns)[:, 1]
size = abs(truth[1:]).max()
print(f"the truth is sure to {np.sqrt((abs(coarse - truth) ** 2).sum()) / size / 3:.1e}")
base = None
for steps in (200, 100, 50):
    for name, knobs in (("today", {}), ("one evaluation", GROUND), ("and the parabola", {**GROUND, "FOUR_CURVE": "1"}), ("and the period's guess", {**GROUND, "FOUR_PERIOD": "1e-8"})):
        rows, count = run(steps, knobs)
        base = base or count
        found = {rule: rules.harmonics(rows, PERIOD, rule, turns)[:, 1] for rule in ("lines, 200", "bend, integral")}
        thd = {rule: 100 * np.sqrt((abs(one[2:]) ** 2).sum()) / abs(one[1]) for rule, one in found.items()}
        print(f"{steps:4} steps, {name:24} {count / 1e9:6.2f} G, {count / base:.3f}; error by the lines {np.sqrt((abs(found['lines, 200'] - truth) ** 2).sum()) / size:.2e}, by the bend {np.sqrt((abs(found['bend, integral'] - truth) ** 2).sum()) / size:.2e}; distortion {thd['lines, 200']:.4f} and {thd['bend, integral']:.4f}%", flush=True)
print(f"distortion of the truth {100 * np.sqrt((abs(truth[2:]) ** 2).sum()) / abs(truth[1]):.4f}%")
