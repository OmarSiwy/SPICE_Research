#!/usr/bin/env python3
"""References for judging runs on another grid, each with its own resolution.

    TESTBED_DATA=<own folder> python3 reference.py <case> ...

ngspice's rule in the testbed at a longest step of 0.25 ps, reltol 1e-5, vntol 1e-8, kept at its own points every 0.5 ps and
at every corner: `<case>.ref`. The same at 0.5 ps gives the resolution: the trapezoid's error falls four times with half the
step, so a third of what the halving moves is what is left. It must be under 0.5% of ngspice's error, worst and root mean
square, else the longest step is halved once more. The testbed's own `.fine` holds points 1 ps apart that are read along lines: at a
20 ps edge a line misses the curve by up to h^2/8 x'' = 1 mV, which is why it is not used here.

`read` gives a table at any time by the cubic through four points of one stretch between corners: a kink is never crossed.
"""
import json
import os
import subprocess
import sys
import tempfile

import numpy as np

DATA = os.environ["TESTBED_DATA"]
PROGRAM = os.environ.get("TESTBED_PROGRAM", os.path.join(DATA, "build", "testbed"))
RECORD = os.path.join(os.path.dirname(os.path.abspath(__file__)), "references.json")


def table(path):
    head = np.fromfile(path, np.int64, 2)
    return np.fromfile(path, np.float64, offset=16).reshape(head[0], head[1] + 1)


def deck(case):
    """(columns of the nodes no source holds, corner times, end) of a case."""
    names, held, corners, end = {}, set(), {0.0}, 0.0
    pulses = []
    for line in open(os.path.join(DATA, "cases", case + ".txt")):
        f = line.split()
        if f[0] == "node":
            names[f[1]] = len(names)
        elif f[0] in ("vdc", "vpulse"):
            held.add(names[f[1]])
            if f[0] == "vpulse":
                pulses.append([float(v) for v in f[5:10]])
        elif f[0] == "tran":
            end = float(f[2])
    for delay, rise, fall, width, period in pulses:
        n = 0
        while delay + n * period < end:
            t = delay + n * period
            corners |= {c for c in (t, t + rise, t + rise + width, t + rise + width + fall) if c < end}
            n += 1
    return np.array([k for k in range(len(names)) if k not in held]), np.array(sorted(corners | {end})), end


def read(t, x, corners, at):
    """Rows of x (one a time t) at the times `at`, by the cubic through four neighbours of one stretch between corners."""
    near = 1e-17
    k = np.clip(np.searchsorted(t, at + near, side="right") - 1, 0, len(t) - 2)
    edges = np.unique(np.concatenate([[0], np.searchsorted(t, corners - near), [len(t) - 1]]))
    edges = edges[edges < len(t)]
    piece = np.clip(np.searchsorted(edges, k, side="right") - 1, 0, len(edges) - 2)
    low, high = edges[piece], edges[piece + 1]
    count = np.minimum(high - low + 1, 4)
    first = np.clip(k - 1, low, np.maximum(high - count + 1, low))
    out = np.zeros((len(at), x.shape[1]))
    for points in (2, 3, 4):
        rows = np.nonzero(count == points)[0]
        if len(rows) == 0:
            continue
        index = first[rows][:, None] + np.arange(points)
        ts = t[index]
        for j in range(points):
            w = np.ones(len(rows))
            for m in range(points):
                if m != j:
                    w *= (at[rows] - ts[:, m]) / (ts[:, j] - ts[:, m])
            out[rows] += w[:, None] * x[index[:, j]]
    return out


def lines(t, x, at):
    k = np.clip(np.searchsorted(t, at, side="right") - 1, 0, len(t) - 2)
    u = ((at - t[k]) / (t[k + 1] - t[k]))[:, None]
    return x[k] * (1 - u) + x[k + 1] * u


def size(d, at):
    w = np.gradient(at)
    return float(np.abs(d).max()), float(np.sqrt((w * (d.astype(float) ** 2).mean(1)).sum() / w.sum()))


def load(case):
    path = os.path.join(DATA, "cases", case + ".ref")
    rows, columns = np.fromfile(path, np.int64, 2)
    t = np.fromfile(path, np.float64, rows, offset=16)
    return t, np.fromfile(path, np.float32, rows * columns, offset=16 + 8 * rows).reshape(rows, columns)


def run(case, longest, print_step, keep, columns, corners):
    """The testbed's trapezoid with steps of at most `longest`, thinned to about one point in `keep` seconds."""
    with tempfile.TemporaryDirectory(dir=DATA) as work:
        out = os.path.join(work, "w")
        command = [PROGRAM, "tran", case, f"data={DATA}", "rel=1e-5", "volt=1e-8", "current=1e-14", "charge=1e-16", "most_rounds=2000000", f"longest_step_scale={longest / print_step}", f"waveform={out}"]
        done = subprocess.run(command, capture_output=True, text=True)
        if done.returncode:
            raise SystemExit(f"{case}: {done.stderr}")
        head = np.fromfile(out, np.int64, 2)
        data = np.memmap(out, np.float64, "r", 16, (head[0], head[1] + 1))
        t = np.array(data[:, 0])
        hit = np.minimum(np.searchsorted(t, corners[corners > 0] - 1e-17), len(t) - 1)
        chosen = set(hit.tolist()) | {0, len(t) - 1} | set((hit[hit > 0] - 1).tolist())
        last = -1.0
        for k, now in enumerate(t):
            since = now - corners[np.searchsorted(corners, now + 1e-17, side="right") - 1]
            if now - last >= keep * .999 or since < 6 * keep:       # behind a corner a wire answers like t^1.5: keep all
                chosen.add(k)
                last = now
        chosen = np.array(sorted(chosen))
        start = table(os.path.join(DATA, "cases", case + ".ngspice"))[0, 1:][columns]
        x = np.vstack([start.astype(np.float32), np.stack([data[k, 1:][columns].astype(np.float32) for k in chosen])])
        return np.concatenate([[0.0], t[chosen]]), x


def main():
    record = json.load(open(RECORD)) if os.path.exists(RECORD) else {}
    for case in sys.argv[1:]:
        columns, corners, end = deck(case)
        print_step = min(float(next(l for l in open(os.path.join(DATA, "cases", case + ".txt")) if l.startswith("tran ")).split()[1]), end / 50)
        stock = table(os.path.join(DATA, "cases", case + ".ngspice"))
        longest = .25e-12
        coarse = run(case, 2 * longest, print_step, .5e-12, columns, corners)
        for _ in range(3):
            t, x = run(case, longest, print_step, .5e-12, columns, corners)
            moved = [v / 3 for v in size(read(*coarse, corners, t) - x, t)]
            own = size(stock[1:, 1:][:, columns] - read(t, x, corners, stock[1:, 0]), stock[1:, 0])
            line = size(lines(stock[:, 0], stock[:, 1:][:, columns], t) - x, t)
            theirs = [min(own[0], line[0]), min(own[1], line[1])]
            left = [m / e for m, e in zip(moved, theirs)]
            print(f"{case}: {longest * 1e12:g} ps, {len(t)} points; left {moved[0] * 1e3:.4f} mV worst, {moved[1] * 1e3:.5f} rms; ngspice {own[0] * 1e3:.3f} {own[1] * 1e3:.4f} at its points, {line[0] * 1e3:.3f} {line[1] * 1e3:.4f} along lines: {100 * left[0]:.2f}% {100 * left[1]:.2f}%", flush=True)
            if max(left) < .005:
                break
            coarse, longest = (t, x), longest / 2
        with open(os.path.join(DATA, "cases", case + ".ref"), "wb") as file:
            np.array(x.shape, np.int64).tofile(file)
            t.astype(np.float64).tofile(file)
            x.astype(np.float32).tofile(file)
        record[case] = {"longest_ps": longest * 1e12, "resolution_worst": round(left[0], 5), "resolution_rms": round(left[1], 5), "ngspice_mV": [round(v * 1e3, 5) for v in (*own, *line)]}
        json.dump(record, open(RECORD, "w"), indent=1, sort_keys=True)


if __name__ == "__main__":
    main()
