#!/usr/bin/env python3
"""The start of a layout's transient: the block run for 3 ns from zero volts under its own pulses, at loose tolerances.

    python3 -I settle.py <name> ...     writes $MATRIX_DATA/cases/<name>.ngspice (one row: the state the deck starts from)

No operating point: a block of latches has many, and nets whose driver is a macro have none.
"""
import json
import os
import subprocess
import sys

import numpy as np

DATA = os.environ.get("MATRIX_DATA", "/home/claude/work/testbed-data-matrix")
SETTLED = 3e-9


def table(path, rows):
    with open(path, "wb") as out:
        np.array([rows.shape[0], rows.shape[1] - 1], np.int64).tofile(out)
        rows.astype(np.float64).tofile(out)


def settle(name):
    base = os.path.join(DATA, "cases", name)
    lines, nodes = [], 0
    for line in open(base + ".txt"):
        words = line.split()
        nodes += words[0] == "node"
        if words[0] == "vpulse":
            delay, period = float(words[5]), float(words[9])
            words[5] = repr(round((delay + SETTLED) % period, 15))
            line = " ".join(words) + "\n"
        lines.append(f"tran 1e-11 {SETTLED!r}\n" if words[0] == "tran" else line)
    trial = base + "_settle"
    open(trial + ".txt", "w").writelines(lines)
    table(trial + ".ngspice", np.array([[0.0, 1.2] + [0.0] * (nodes - 1)]))
    order = os.path.join(os.path.dirname(os.path.abspath(__file__)), "orders", name + ".metis.order")
    order = order if os.path.exists(order) else "amd"
    run = subprocess.run([os.path.join(DATA, "testbed-build", "testbed"), "tran", name + "_settle", "ideas=Y5c", "ratio=1e9", "shelf=40", "same_a=1.1", f"order={order}", f"data={DATA}", "scale=10", f"waveform={trial}.wave"],
                         check=True, capture_output=True, text=True)
    result = json.loads(run.stdout)
    print(name, f"{result['seconds']:.1f} s", {k: result["counts"][k] for k in ("steps", "rejected", "iterations", "at_breakpoint", "limited")}, flush=True)
    with open(trial + ".wave", "rb") as file:
        points, columns = np.fromfile(file, np.int64, 2)
        file.seek(16 + 8 * (points - 1) * (columns + 1))
        last = np.fromfile(file, np.float64, columns + 1)
    last[0] = 0
    table(base + ".ngspice", last[None, :])
    os.remove(trial + ".wave")


if __name__ == "__main__":
    for case in sys.argv[1:]:
        settle(case)
