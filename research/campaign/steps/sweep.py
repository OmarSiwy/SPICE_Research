#!/usr/bin/env python3
"""Is a step rule's gain real or luck of its grid? Work against error, read everywhere and not only at the rule's own points.

    TESTBED_DATA=<own folder> python3 sweep.py <case> <ideas or -> [name=value ...] [/ <ideas> [name=value ...]] ...

The testbed reads an error at the points a run publishes, so a rule that publishes no point where the answer is hard looks
better than it is. Here every run is also read at each time of the fine run (1 ps): along lines, as `wrdata` writes it, and
along a monotone cubic. Seven tolerance scales a rule; the work at the error ngspice reaches at its defaults is read
between two scales, for the worst node and for the root mean square, on each of the three readings. The last column of a
rule is its least saving over the first four: the cubic is printed for information. It is a poor reader, up to nine times
further from the fine run than the lines at tight tolerances (22 Dec, after the first three cases were seen; the least
over all six is printed beside it). Rows are printed for the curve itself, so that a lucky dip shows.
"""
import json
import math
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from scipy.interpolate import PchipInterpolator

DATA = os.environ["TESTBED_DATA"]
PROGRAM = os.path.join(DATA, "build", "testbed")
SCALES = [float(v) for v in os.environ.get("SCALES", "4 2 1.4 1 0.7 0.5 0.25").split()]
READINGS = ("own worst", "own rms", "line worst", "line rms", "cubic worst", "cubic rms")


def table(path):
    head = np.fromfile(path, np.int64, 2)
    return np.fromfile(path, np.float64, offset=16).reshape(head[0], head[1] + 1)


def run(case, fine, start, ideas, settings, scale):
    with tempfile.TemporaryDirectory() as work:
        out = os.path.join(work, "w")
        done = subprocess.run([PROGRAM, "tran", case, f"ideas={ideas}", f"data={DATA}", f"scale={scale}", f"waveform={out}", *settings], capture_output=True, text=True)
        if done.returncode:
            return None
        result = json.loads(done.stdout)
        w = np.vstack([start, table(out)])
    t, inside = fine[:, 0], fine[:, 0] <= w[-1, 0] * (1 + 1e-12)
    errors = [result["error"]["worst"], result["error"]["rms"]]
    weight = np.gradient(t[inside])
    at = np.minimum(t[inside], w[-1, 0])
    k = np.clip(np.searchsorted(w[:, 0], at, side="right") - 1, 0, len(w) - 2)
    u = ((at - w[k, 0]) / (w[k + 1, 0] - w[k, 0]))[:, None]
    line = w[k, 1:] * (1 - u) + w[k + 1, 1:] * u
    for values in (line, PchipInterpolator(w[:, 0], w[:, 1:], axis=0)(at)):
        d = values - fine[inside, 1:]
        errors += [np.abs(d).max(), math.sqrt((weight * (d * d).mean(1)).sum() / weight.sum())]
    c = result["counts"]
    return {"scale": scale, "errors": errors, "steps": c["steps"], "rejected": c["rejected"], "iterations": c["iterations"], "rounds": c["rounds"], "evaluations": c["evaluations"]}


def work_at(rows, reading, error, term):
    """As testbed.Curve: the error of a tolerance is the worst at it or at any tighter one."""
    points, worst = [], 0.0
    for r in sorted((r for r in rows if r), key=lambda r: r["scale"]):
        worst = max(worst, r["errors"][reading])
        points.append((worst, r[term]))
    if points[0][0] > error:
        return math.inf, ">"
    inside = [p for p in points if p[0] <= error]
    if len(inside) == len(points):
        return inside[-1][1], "<"
    (e0, w0), (e1, w1) = inside[-1], points[len(inside)]
    u = math.log(error / e0) / math.log(e1 / e0)
    return math.exp(math.log(w0) * (1 - u) + math.log(w1) * u), "="


def main():
    case, rules, current = sys.argv[1], [("", [])], None
    for word in " ".join(sys.argv[2:]).split("/"):
        words = word.split()
        rules.append(("" if words[0] == "-" else words[0], words[1:]))
    fine, start = table(os.path.join(DATA, "cases", case + ".fine")), table(os.path.join(DATA, "cases", case + ".ngspice"))[:1]
    jobs = [(rule, s) for rule in rules for s in SCALES]
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        done = list(pool.map(lambda j: run(case, fine, start, j[0][0], j[0][1], j[1]), jobs))
    curves = [done[k * len(SCALES):(k + 1) * len(SCALES)] for k in range(len(rules))]
    base = next(r for r in curves[0] if r and r["scale"] == 1)
    print(f"{case}: mV at the points of the run (worst, rms), along lines, along a cubic")
    for (ideas, settings), rows in zip(rules, curves):
        print(f"  {ideas or 'ngspice'} {' '.join(settings)}")
        for r in rows:
            if r:
                print(f"    scale {r['scale']:5g}: {r['steps']:5d} steps {r['rejected']:4d} rej {r['iterations']:6d} iters {r['rounds']:6d} rounds | " + " ".join(f"{e * 1e3:8.3f}" for e in r["errors"]))
        for term in ("iterations", "rounds"):
            if term == "rounds" and "r5w-W" not in ideas:
                continue
            gains = []
            for k in range(6):
                (b, _), (w, mark) = work_at(curves[0], k, base["errors"][k], term), work_at(rows, k, base["errors"][k], term)
                gains.append((b / w if w else 0, mark))
            print(f"    fewer {term} at ngspice's error: " + ", ".join(f"{name} {g:.2f}{'' if m == '=' else m}" for name, (g, m) in zip(READINGS, gains)) + f" | least {min(g for g, _ in gains[:4]):.2f}, with the cubic {min(g for g, _ in gains):.2f}")


if __name__ == "__main__":
    main()
