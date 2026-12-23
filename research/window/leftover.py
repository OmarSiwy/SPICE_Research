#!/usr/bin/env python3
"""What is left between the window's steps and the loop's, against a line written before its first run.

    python3 leftover.py <window-added>      from a machine with the testbed's cases ($TESTBED_DATA)

`method.py`'s line (a), steps equal to 1e-6 of themselves, fails on 6 of 63 runs at e5fc98c: `logic_100_t50` and
`logic_100_rc` at widths 4, 8 and 16, at most 7.6e-6 apart, every count equal. It stays failed. The question here is why:
Newton stops at a tolerance, and what it leaves depends on how many iterations a step got, which differs between the two;
or the window computes something else.

**The line.** With Newton's tolerances (`reltol`, `abstol`, `vntol`) 100 times tighter and `trtol` 100 times larger, which
leaves the truncation rule as it was, those six runs accept and reject as many steps as the loop, and every step is as
long as the loop's to 1e-6 of itself. If one is not, the window is at fault, not Newton's leftover. Exit 0 or 1.
"""
import os
import subprocess
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import added  # noqa: E402

CASES, RUNS, SAME = ("logic_100_t50", "logic_100_rc"), ("1u", "4", "8", "16"), 1e-6


def solved(program, case, factor):
    """Each run's counts and its accepted times, Newton's tolerances `factor` times tighter."""
    with tempfile.TemporaryDirectory() as folder:
        done = subprocess.run([program, added.deck(case), f"points={folder}", f"tight={factor}", *RUNS], capture_output=True, text=True, check=True)
        rows = {fields[1]: dict(zip(fields[::2], fields[1::2])) for fields in (line.split() for line in done.stdout.splitlines())}
        times = {}
        for run in RUNS:
            path = os.path.join(folder, run)
            count, nodes = (int(value) for value in np.fromfile(path, np.uint64, 2))
            times[run] = np.fromfile(path, np.float64, offset=16).reshape(count, nodes + 1)[:, 0]
    return {run: (int(rows[run]["accepted"]), int(rows[run]["rejected"]), int(rows[run]["iterations"]), np.diff(times[run])) for run in RUNS}


def main():
    program, broken = os.path.abspath(sys.argv[1]), []
    print("| Case | Tolerances | Loop: steps; rejected; iterations | " + " | ".join(f"W = {run}: steps; rejected; longest step off" for run in RUNS[1:]) + " |")
    print("|---|---|---|" + "---|" * (len(RUNS) - 1))
    for case in CASES:
        for factor in (1, 10, 100):
            rows = solved(program, case, factor)
            loop, text = rows["1u"], ""
            for run in RUNS[1:]:
                mine = rows[run]
                off = float((np.abs(mine[3] - loop[3]) / loop[3]).max()) if len(mine[3]) == len(loop[3]) else np.inf
                text += f" {mine[0]}; {mine[1]}; {off:.1e} |"
                if factor == 100 and (mine[:2] != loop[:2] or off > SAME):
                    broken.append(f"{case} at {run}")
            print(f"| `{case}` | 1/{factor} | {loop[0]}; {loop[1]}; {loop[2]} |{text}", flush=True)
    print("the rest is Newton's leftover: " + ("holds" if not broken else "FAILS on " + ", ".join(broken)))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
