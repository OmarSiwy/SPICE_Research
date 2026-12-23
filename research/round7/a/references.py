#!/usr/bin/env python3
"""How far waveforms lie from the finer reference, node by node: the fine reference itself, ngspice's own run, and runs of ours.

    python3 -I references.py <case> [<waveform file> ...]      TESTBED_DATA=<folder>; needs cases/<case>.fine and .finer

A run is read along its lines at the finer run's times that lie on the picosecond (testbed's error_at_fine). `later`: by how much
its edges (over 2 V/ns) come late, in ps, over tenths of the run. `quiet`: rms of all other points.
"""
import os
import sys

import numpy as np

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")


def table(path):
    with open(path, "rb") as file:
        rows, columns = np.fromfile(file, np.int64, 2)
    return np.memmap(path, np.float64, "r", 16, (rows, columns + 1))


def apart(run, best, times):
    t, r = np.array(best[:, 0]), np.array(run[:, 0])
    square = quiet = edge = 0.0
    n_quiet = n_edge = worst = 0
    tenths = [[0.0, 0.0] for _ in range(10)]
    for block in np.array_split(times, 60):
        at = t[block]
        i = np.clip(np.searchsorted(r, at), 1, len(r) - 1)
        u = ((at - r[i - 1]) / (r[i] - r[i - 1]))[:, None]
        e = run[i - 1, 1:] * (1 - u) + run[i, 1:] * u - best[block, 1:]
        slope = (best[block + 3, 1:] - best[block - 3, 1:]) / (t[block + 3] - t[block - 3])[:, None]
        fast = abs(slope) > 2e9
        part = tenths[min(9, int(10 * at[0] / t[-1]))]
        part[0] -= (e[fast] * slope[fast]).sum(); part[1] += (slope[fast] ** 2).sum()
        square += (e ** 2).sum(); edge += (e[fast] ** 2).sum(); n_edge += fast.sum(); n_quiet += (~fast).sum()
        worst = max(worst, abs(e).max())
    quiet = square - edge
    later = " ".join(f"{1e12 * a / b:.2f}" if b else "-" for a, b in tenths)
    return f"rms {1e3 * (square / (n_quiet + n_edge)) ** .5:.3f} mV, worst {1e3 * worst:.2f}, quiet {1e3 * (quiet / n_quiet) ** .5:.3f}, edges {1e3 * (edge / max(1, n_edge)) ** .5:.2f}, later {later}"


def main():
    case, runs = sys.argv[1], sys.argv[2:]
    path = os.path.join(DATA, "cases", case)
    best = table(path + ".finer")
    times = np.arange(6, len(best) - 6, max(1, len(best) // 5000))
    for name, file in [("fine", path + ".fine"), ("ngspice", path + ".ngspice"), *((os.path.basename(f), f) for f in runs)]:
        run = table(file)
        if len(run) > 2:
            print(f"{case} {name}, {len(run)} points: {apart(run, best, times)}", flush=True)


if __name__ == "__main__":
    main()
