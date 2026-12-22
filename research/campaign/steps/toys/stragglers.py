#!/usr/bin/env python3
"""What stopping early is worth (ES15-Cancel): sixteen supplies from 0.85 to 1.30 V as the lanes of one generation.

    TESTBED_DATA=<own folder> python3 toys/stragglers.py

Each lane is a run of the testbed with steps of its own. A batch that waits for its last lane spends sixteen times the
longest run; a scheduler that hands a free lane its next run spends the sum. A measure known early (the first decision of
`sampler_100`, 0.3 ns after its clock) ends the run there: the steps behind it are lost work.
Kill line, set before the first run: dead if both together leave under 3% to save.
"""
import json
import os
import subprocess
import sys
import tempfile

import numpy as np

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import cases_path  # noqa: E402,F401
import own  # noqa: E402
import cases  # noqa: E402
import compare  # noqa: E402

program = os.path.join(cases.DATA, "build", "testbed")
for name, known in (("logic_100", None), ("sampler_100", .57e-9)):
    counts, early = [], []
    for mv in range(850, 1301, 30):
        case = f"{name}_v{mv}"
        base = os.path.join(cases.DATA, "cases", case)
        d = cases.describe(case)
        d.watch = list(d.nodes)
        open(base + ".txt", "w").write(d.core_text())
        if not os.path.exists(base + ".ngspice"):       # the start: ngspice's operating point
            with tempfile.TemporaryDirectory(dir=cases.DATA) as work:
                deck, files = cases.in_parts(d.ngspice_deck(os.path.join(work, "out")), os.path.join(work, "out"), d.nodes)
                compare.run_ngspice(compare.NGSPICE, deck, work, "deck")
                cases.write_table(base + ".ngspice", cases.read_parts(files))
        with tempfile.TemporaryDirectory(dir=cases.DATA) as work:
            r = json.loads(subprocess.run([program, "tran", case, f"data={cases.DATA}", f"waveform={work}/w"], capture_output=True, text=True).stdout)
            t = cases.read_table(f"{work}/w")[:, 0]
        counts.append(r["counts"]["iterations"])
        early.append((t <= (known or t[-1])).mean())
    counts = np.array(counts)
    print(f"{name}: iterations a lane {counts.min()} to {counts.max()}, mean {counts.mean():.0f}: a batch that waits wastes {100 * (1 - counts.mean() / counts.max()):.0f}%"
          + (f"; the decision is known after {100 * np.mean(early):.0f}% of the steps" if known else ""))
