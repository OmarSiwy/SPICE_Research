#!/usr/bin/env python3
"""Does a circuit multiply whatever it is given? Then an added error over its limit says nothing of the arm.
    doubt.py <today's driver> <the other driver> <deck.txt>...
On each circuit's own grid, every transistor evaluated: how far a run whose tolerances are a hundredth of the deck's lies from one at a ten-thousandth, in uV,
rms and worst, beside ngspice's point, the updated one and the other driver's replay. A memory whose cells, or a comparator whose latch, starts between its two
states has the first as large as the rest."""
import os
import re
import subprocess
import sys

import numpy as np

TOLERANCES = {"reltol": 1e-3, "abstol": 1e-12, "vntol": 1e-6}


def run(driver, deck, scale, pins):
    # Every tolerance but chgtol down and trtol up by as much leaves the rule of the step as it is.
    done = subprocess.run([driver, deck, "/dev/stdout", "workers=1", "repeats=1", *(f"accuracy.{k}={float(v * scale)!r}" for k, v in TOLERANCES.items()), f"accuracy.trtol={7 / scale!r}", *pins], capture_output=True, text=True)
    if done.returncode or "\nstatus complete" not in done.stdout:
        return None
    return np.array([[float(v) for v in line.split()[1:]] for line in done.stdout.split("\n") if line.startswith("row")])


whole = ["bypass=none", "published=updated"]
for deck in sys.argv[3:]:
    careful = run(sys.argv[1], deck, 1e-4, [*whole, "accuracy.itl4=60"])
    arms = [("a hundredth", run(sys.argv[1], deck, 1e-2, [*whole, "accuracy.itl4=60"])), ("ngspice's point", run(sys.argv[1], deck, 1, ["bypass=none", "published=linearised"])),
            ("updated", run(sys.argv[1], deck, 1, whole)), ("replay", run(sys.argv[2], deck, 1, ["bypass=budget"]))]
    line = f"{os.path.basename(deck)[:-4]:26}"
    for name, rows in arms if careful is not None else ():
        off = None if rows is None or len(rows) != len(careful) else 1e6 * np.abs(rows[:, 1:] - careful[:, 1:])
        line += f" | {name}: " + ("no answer or another grid" if off is None else f"{np.sqrt(np.mean(off ** 2)):.3g} {off.max():.3g}")
    print(line if careful is not None else line + " the careful run fails", flush=True)
