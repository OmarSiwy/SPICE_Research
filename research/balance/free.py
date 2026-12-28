#!/usr/bin/env python3
"""Trial E, measured: python3 -I free.py <circuit-spice built with e-free.patch> [part of a name]
`.pss` of 256 steps on the driven decks of shoot.py, by the dense update and by products with the period map: instructions in millions less those of `.op`,
the ratio, the Krylov steps of each period of shooting, and how far the two orbits are apart over the swing of the column (columns under 1e-9 of the largest left out)."""
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import count  # noqa: E402
import decks  # noqa: E402
import krylov_shooting  # noqa: E402
from corpus import plots_of  # noqa: E402


def ran(deck, card):
    import subprocess
    import tempfile
    with tempfile.TemporaryDirectory() as folder:
        open(f"{folder}/d.cir", "w").write(f"trial\n{deck}{card}\n.end\n")
        told = subprocess.run([count.PERF, "stat", "-x,", "-e", "instructions:u", "-o", f"{folder}/count", sys.argv[1], f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True)
        instructions = int(next(line for line in open(f"{folder}/count") if "instructions" in line).split(",")[0])
        plot = next((plot for plot in plots_of(open(f"{folder}/o.raw", "rb").read()) if "Steady" in plot[0]), None) if os.path.exists(f"{folder}/o.raw") else None
        text = told.stdout + told.stderr
        values = None if plot is None or "NOT COMPLETE" in text else np.array([[abs(plot[2].at(row, column)) if False else plot[2].at(row, column).real for column in range(1, len(plot[1]))] for row in range(len(plot[2]))])
        return instructions, values, re.findall(r"FREE n=\d+ krylov=(\d+)", text)


print(f"{'deck':34}{'n':>5}{'dense':>10}{'free':>9}{'ratio':>7}  Krylov steps; apart over the swing")
for name, kind, deck, tone, _ in decks.every():
    if name not in krylov_shooting.NAMES or tone.startswith("v(") or len(sys.argv) > 2 and sys.argv[2] not in name:
        continue
    empty = count.counted(sys.argv[1], deck, ".op")[0]
    os.environ.pop("BAL_FREE", None)
    dense, one, _ = ran(deck, f".pss {tone} 256")
    os.environ["BAL_FREE"] = "1"
    free, two, steps = ran(deck, f".pss {tone} 256")
    if one is None or two is None:
        print(f"{name:34} an answer from {'neither' if one is None and two is None else 'one alone'}")
        continue
    swing = one.max(axis=0) - one.min(axis=0)
    kept = swing > 1e-9 * np.maximum(np.abs(one).max(axis=0), 1e-12)
    apart = float((np.abs(one - two).max(axis=0)[kept] / swing[kept]).max())
    print(f"{name:34}{one.shape[1]:5}{(dense - empty) / 1e6:10.1f}{(free - empty) / 1e6:9.1f}{(free - empty) / (dense - empty):7.3f}  {' '.join(steps)}; {apart:.1e}", flush=True)
