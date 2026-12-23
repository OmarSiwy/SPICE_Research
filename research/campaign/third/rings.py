#!/usr/bin/env python3
"""Does an oscillator keep its period and its amplitude over the whole run? A and a setting against the fine reference.

    python3 rings.py <case>,... "<name=value ...>"        cases without a ring that runs are passed over

Of every node that crosses the middle of its swing upwards at least twice in the reference, after the first tenth of the
run: period = the mean distance of those crossings, first to last, each placed by a cubic; amplitude = the mean over the cycles
of highest less lowest, read off the cubic at eight places a step. Errors: relative, of the worst node; and of each node's
last crossing, in ps (the drift).
"""
import os
import subprocess
import sys

import numpy as np

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")


def table(path):
    with open(path, "rb") as file:
        rows, columns = np.fromfile(file, np.int64, 2)
    t = np.fromfile(path, np.float64, offset=16).reshape(rows, columns + 1)
    return t[:, 0], t[:, 1:]


def spline_slopes(t, x):                        # of a cubic through four neighbours
    s = np.empty_like(x)
    for k in range(len(t)):
        lo = min(max(k - 1, 0), len(t) - 4)
        j = np.arange(lo, lo + 4)
        for_k = 0
        for n in j:
            others = [m for m in j if m != n]
            w = sum(np.prod([(t[k] - t[m]) for m in others if m != o]) for o in others) / np.prod([t[n] - t[m] for m in others])
            for_k = for_k + w * x[n]
        s[k] = for_k
    return s


def hermite(t, x, s, k, u):
    h = t[k + 1] - t[k]
    return (1 + 2 * u) * (1 - u) ** 2 * x[k] + u * (1 - u) ** 2 * h * s[k] + u * u * (3 - 2 * u) * x[k + 1] - u * u * (1 - u) * h * s[k + 1]


def read(t, x, s, middle, begin):
    """Upward crossings of `middle`, and the mean swing between them."""
    up = np.flatnonzero((x[:-1] < middle) & (x[1:] >= middle) & (t[:-1] > begin))
    if len(up) < 2:
        return None
    at = []
    for k in up:
        lo, hi = 0.0, 1.0
        for _ in range(45):
            mid = (lo + hi) / 2
            lo, hi = (mid, hi) if hermite(t, x, s, k, mid) < middle else (lo, mid)
        at.append(t[k] + lo * (t[k + 1] - t[k]))
    u = np.linspace(0, 1, 9)[:, None]
    k = np.arange(up[0], up[-1])
    inside = hermite(t, x, s, k, u)
    high = [inside[:, a - up[0]:b - up[0]].max() - inside[:, a - up[0]:b - up[0]].min() for a, b in zip(up[:-1], up[1:])]
    return np.array(at), float(np.mean(high)), float(high[-1])


def main():
    for case in sys.argv[1].split(","):
        path = os.path.join(DATA, "cases", case)
        if ("ring" not in case and "tank" not in case) or not os.path.exists(path + ".fine"):
            continue
        t, x = table(path + ".fine")
        begin = t[-1] / 10
        some = [n for n in range(x.shape[1]) if np.ptp(x[t > begin, n]) > .02][::max(1, x.shape[1] // 60)]
        fine = {}
        slopes = spline_slopes(t, x[:, some]) if some else None
        for j, n in enumerate(some):
            middle = (x[t > begin, n].max() + x[t > begin, n].min()) / 2
            got = read(t, x[:, n], slopes[:, j], middle, begin)
            if got:
                fine[n] = (middle, got)
        if not fine:
            print(f"{case}: no node goes round once"); continue
        print(f"{case}: {len(fine)} nodes, {min(len(g[0]) for _, g in fine.values())} to {max(len(g[0]) for _, g in fine.values())} cycles, period {1e12 * np.median([(g[0][-1] - g[0][0]) / (len(g[0]) - 1) for _, g in fine.values()]):.1f} ps")
        for name, options in (("A", ""), (sys.argv[2], sys.argv[2])):
            out = f"/tmp/rings_{os.getpid()}"
            subprocess.run([os.path.join(DATA, "build", "testbed"), "tran", case, "data=" + DATA, "ideas=a-timed", "waveform=" + out, *options.split()], capture_output=True, check=True)
            tt, y = table(out); os.remove(out)
            at = list(fine)
            s = spline_slopes(tt, y[:, at])
            period, swing, last, drift, lost = 0, 0, 0, 0, 0
            for j, n in enumerate(at):
                middle, (c, a, z) = fine[n]
                got = read(tt, y[:, n], s[:, j], middle, begin)
                if not got or len(got[0]) != len(c):
                    lost += 1; continue
                d, b, zz = got
                period = max(period, abs((d[-1] - d[0]) / (c[-1] - c[0]) - 1)); swing = max(swing, abs(b / a - 1)); last = max(last, abs(zz / z - 1)); drift = max(drift, abs(d[-1] - c[-1]))
            print(f"  {name:40s} period off {period:.2e}, swing off {swing:.2e} (last cycle {last:.2e}), last crossing off {1e12 * drift:.3f} ps" + (f", {lost} nodes with another number of cycles" if lost else ""), flush=True)


if __name__ == "__main__":
    main()
