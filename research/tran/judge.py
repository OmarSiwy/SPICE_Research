#!/usr/bin/env python3
"""Total error of arms against a careful run of our own, by pairs of runs whose tolerances move by a thousandth.
    judge.py <pairs> <folder> <reference driver> <deck.txt>... -- <name>=<driver>[,pin=value or VARIABLE:value]...
The first arm is what the others are held against, each pair at the same tolerances. Error: over the watched nodes at the run's own points, rms and worst,
the careful run read between its points by a cubic spline between corners. The careful run: every device evaluated, tolerances a tenth, the longest step a sixteenth; beside it stands how far one at an eighth lies, as a share of the first arm's error."""
import concurrent.futures
import os
import re
import subprocess
import sys

import numpy as np
from scipy.interpolate import CubicSpline

TOLERANCES = {"reltol": 1e-3, "abstol": 1e-12, "vntol": 1e-6, "chgtol": 1e-14}


def run(driver, deck, out, scale, pins):
    asked = [f"accuracy.{k}={float(v * scale)!r}" for k, v in TOLERANCES.items()]
    variables = dict(p.split(":") for p in pins if ":" in p)
    done = subprocess.run([driver, deck, out, "workers=1", "repeats=1", *asked, *(p for p in pins if ":" not in p)], env=os.environ | variables, capture_output=True, text=True)
    text = open(out).read() if done.returncode == 0 else ""
    if "\nstatus complete" not in text:
        sys.exit(f"{driver} {pins} did not complete {deck}: {done.returncode} {done.stderr[-300:]}")
    os.remove(out)
    rows = np.array([[float(v) for v in line.split()[1:]] for line in text.split("\n") if line.startswith("row")])
    return rows, int(re.search(r"^iterations (\d+)", text, re.M)[1])


def corners(deck):
    """Where a pulse of the deck bends."""
    found, end = {0.0}, 0.0
    for line in open(deck):
        w = line.split()
        if w and w[0] == "tran":
            end = float(w[2])
    for line in open(deck):
        w = line.split()
        if w and w[0] == "vpulse":
            delay, rise, fall, width, period = map(float, w[5:10])
            for k in range(200):
                at = delay + k * period
                if at > end:
                    break
                found |= {at, at + rise, at + rise + width, at + rise + width + fall}
    return np.array(sorted(t for t in found if t < end) + [end])


def between(reference, bends, times):
    """The careful run at `times`, a spline of its own from corner to corner."""
    out = np.empty((len(times), reference.shape[1] - 1))
    for a, b in zip(bends[:-1], bends[1:]):
        room = 1e-9 * (bends[-1] - bends[0])
        own = reference[(reference[:, 0] >= a - room) & (reference[:, 0] <= b + room)]
        asked = (times >= a - room) & (times <= b + room)
        if not asked.any():
            continue
        out[asked] = CubicSpline(own[:, 0], own[:, 1:])(times[asked]) if len(own) > 3 else np.array([np.interp(times[asked], own[:, 0], c) for c in own[:, 1:].T]).T
    return out


def main():
    split = sys.argv.index("--")
    pairs, folder, careful, decks = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:split]
    arms = [(a.split("=", 1)[0], *a.split("=", 1)[1].split(",")) for a in sys.argv[split + 1:]]
    os.makedirs(folder, exist_ok=True)
    scales = np.linspace(0.999, 1.001, pairs)
    print(f"{'circuit':16}{'own doubt':>10}" + "".join(f"{n + ' rms, worst mV':>24}{'iter':>7}" for n, *_ in arms) + "   over the first: rms, worst, each +- its standard error")
    means = {n: [] for n, *_ in arms[1:]}
    for deck in decks:
        name = os.path.basename(deck)[:-4]
        text = open(deck).read()
        fine = []
        for part in (16, 8):
            path = f"{folder}/{name}.{part}.txt"
            open(path, "w").write(re.sub(r"(?m)^tran (\S+)", lambda m: f"tran {float(m[1]) / part!r}", text))
            fine.append(run(careful, path, path + ".out", 0.1, ["bypass=none", "published=updated"])[0])
        bends = corners(deck)

        def one(job):
            arm, k = job
            rows, iterations = run(arm[1], deck, f"{folder}/{name}.{arm[0]}.{k}.out", scales[k], arm[2:])
            off = rows[:, 1:] - between(fine[0], bends, rows[:, 0])
            return np.sqrt(np.mean(off ** 2)), np.abs(off).max(), iterations

        with concurrent.futures.ThreadPoolExecutor(6) as pool:
            got = {arm[0]: np.array(list(pool.map(one, [(arm, k) for k in range(pairs)]))) for arm in arms}
        off = fine[1][:, 1:] - between(fine[0], bends, fine[1][:, 0])
        base = got[arms[0][0]]
        line = f"{name:16}{np.sqrt(np.mean(off ** 2)) / base[:, 0].mean():10.4f}"
        for n, *_ in arms:
            line += f"{1e3 * got[n][:, 0].mean():14.4f}{1e3 * got[n][:, 1].mean():10.2f}{got[n][:, 2].mean():7.0f}"
        for n, *_ in arms[1:]:
            ratio = got[n][:, :2] / base[:, :2]
            means[n].append(ratio.mean(axis=0))
            error = ratio.std(axis=0, ddof=1) / np.sqrt(pairs)
            line += f"   {n} {ratio[:, 0].mean():.4f} +-{error[0]:.4f} {ratio[:, 1].mean():.4f} +-{error[1]:.4f}"
        print(line, flush=True)
    for n, m in means.items():
        print(f"{n} over {arms[0][0]}, mean of {len(m)} circuits: rms {np.mean([r[0] for r in m]):.4f}, worst {np.mean([r[1] for r in m]):.4f}; most on one: {max(r[0] for r in m):.4f}, {max(r[1] for r in m):.4f}")


main()
