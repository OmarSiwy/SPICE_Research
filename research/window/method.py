#!/usr/bin/env python3
"""Two questions about the window, asked apart, each against a line written before its first run.

    python3 method.py <window-added> [<case>...]      from a machine with the testbed's cases ($TESTBED_DATA)

**(a) Is the window the same method as the loop?** Both publish the updated point. The line: on every case of the testbed's
fast set, `gain` and `attack` included, at widths 4, 8 and 16, the window accepts and rejects as many steps as width 1
publishing `.updated`, and every step is as long as the loop's of the same number to 1e-6 of itself. If it fails, the
window is at fault.

**(b) Does the updated point harm the grid?** The line: on the same 21 cases, the total error of width 1 publishing `.updated`
against the testbed's reference is at most 1.005 times that of width 1 publishing ngspice's point, on both readings (at the
run's own points; along its lines at the reference's times) and in both norms (worst node and time; root mean square).

They come from `added.py`'s line, which stays failed on 1 of 63: `logic_100_rc` at width 4 accepts 418 steps and width 1
with ngspice's point 419. Exit 0 when both hold, else 1.
"""
import os
import subprocess
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "testbed"))
import added  # noqa: E402
import cases  # noqa: E402
import fine  # noqa: E402

RUNS = ("1", "1u", "4", "8", "16")
SAME, HARM = 1e-6, 1.005


def errors(case, table):
    """The four total errors of a run: at its points worst and rms, along its lines worst and rms."""
    judge = cases.read_table(os.path.join(added.DATA, "cases", case + ".fine"))
    corners = fine.corners_of(cases.describe(case))
    t, x = table[1:, 0], table[1:, 1:]
    apart = x - fine.read(judge[:, 0], judge[:, 1:], corners, t)
    weight = np.diff(table[:, 0])
    inside = judge[(judge[:, 0] > 0) & (judge[:, 0] <= table[-1, 0])]
    along = fine.lines(table[:, 0], table[:, 1:], inside[:, 0]) - inside[:, 1:]
    steps = np.diff(np.concatenate([[0], inside[:, 0]]))
    rms = lambda d, w: float(np.sqrt((w * (d * d).mean(1)).sum() / w.sum()))
    return [float(np.abs(apart).max()), rms(apart, weight), float(np.abs(along).max()), rms(along, steps)]


def main():
    program, names = os.path.abspath(sys.argv[1]), sys.argv[2:] or added.CASES
    fault, harm = [], []
    print("| Case | loop, updated point: steps; rejected | " + " | ".join(f"(a) W = {w}: steps; rejected; longest step off" for w in RUNS[2:]) + " | (b) total error over ngspice's: at points worst, rms; along lines worst, rms |")
    print("|---|---|" + "---|" * 4)
    for case in names:
        with tempfile.TemporaryDirectory() as folder:
            done = subprocess.run([program, added.deck(case), f"points={folder}", *RUNS], capture_output=True, text=True)
            if done.returncode:
                print(f"| `{case}` | FAILED {done.stderr.strip().splitlines()[:1]} |", flush=True)
                fault.append(case)
                continue
            rows = {fields[1]: dict(zip(fields[::2], fields[1::2])) for fields in (line.split() for line in done.stdout.splitlines())}
            points = {}
            for run in RUNS:
                shape = np.fromfile(os.path.join(folder, run), np.uint64, 2)
                points[run] = np.fromfile(os.path.join(folder, run), np.float64, offset=16).reshape(int(shape[0]), int(shape[1]) + 1)
        loop, text = rows["1u"], ""
        for run in RUNS[2:]:
            counts = [int(rows[run][key]) for key in ("accepted", "rejected")]
            same = counts == [int(loop[key]) for key in ("accepted", "rejected")]
            off = np.inf
            if len(points[run]) == len(points["1u"]):
                mine, theirs = np.diff(points[run][:, 0]), np.diff(points["1u"][:, 0])
                off = float((np.abs(mine - theirs) / theirs).max())
            good = same and off <= SAME
            text += f" {counts[0]}; {counts[1]}; {off:.1e}{'' if good else ' NO'} |"
            if not good:
                fault.append(f"{case} at {run}")
        over = [mine / theirs for mine, theirs in zip(errors(case, points["1u"]), errors(case, points["1"]))]
        if max(over) > HARM:
            harm.append(case)
        print(f"| `{case}` | {loop['accepted']}; {loop['rejected']} ({rows['1']['accepted']}; {rows['1']['rejected']} at ngspice's point) |{text} " + ", ".join(f"{value:.4f}" for value in over) + f"{'' if max(over) <= HARM else ' NO'} |", flush=True)
    print(f"(a) the window is the loop's method: {'holds' if not fault else f'FAILS on {len(fault)}: ' + ', '.join(fault)}")
    print(f"(b) the updated point does not harm the grid: {'holds' if not harm else f'FAILS on {len(harm)}: ' + ', '.join(harm)}")
    return 1 if fault or harm else 0


if __name__ == "__main__":
    sys.exit(main())
