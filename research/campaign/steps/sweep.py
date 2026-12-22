#!/usr/bin/env python3
"""Is a step rule's gain real or luck of its grid? Work against error, read everywhere and not only at the rule's own points.

    TESTBED_DATA=<own folder> python3 sweep.py <case> <ideas or -> [name=value ...] [/ <ideas> [name=value ...]] ...

The testbed reads an error at the points a run publishes, so a rule that publishes no point where the answer is hard looks
better than it is. Here every run is read against the testbed's fine table (testbed/fine.py; what it leaves open is printed) three ways: at
the run's own points; at every time of that table along lines, as `wrdata` writes it; and there along the cubic through
four points of one stretch between corners, which is what a simulator with dense output would write. Nodes that a source
holds are left out. Seven tolerance scales a rule; the work at the error ngspice reaches at its defaults is read between two
scales, worst and root mean square. The last figure is the least saving over all six.
"""
import json
import math
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
import reference  # noqa: E402
from reference import DATA, PROGRAM, table

SCALES = [float(v) for v in os.environ.get("SCALES", "4 2 1.4 1 0.7 0.5 0.25").split()]
READINGS = ("own worst", "own rms", "line worst", "line rms", "cubic worst", "cubic rms")


class Truth:
    """The testbed's own fine table (testbed/fine.py) and how sure it is, as a share of ngspice's error."""

    def __init__(self, case):
        self.columns, self.corners, _ = reference.deck(case)
        fine = table(os.path.join(DATA, "cases", case + ".fine"))
        self.t, self.x = np.concatenate([[0.0], fine[fine[:, 0] > 0, 0]]), None
        self.start = table(os.path.join(DATA, "cases", case + ".ngspice"))[0, 1:][self.columns]
        self.x = np.vstack([self.start, fine[fine[:, 0] > 0, 1:][:, self.columns]])
        records = {}
        for path in (os.path.join(HERE, "..", "..", "testbed", "cases.json"), os.path.join(HERE, "cases.json")):
            records.update({k: v["fine"] for k, v in json.load(open(path)).items() if "fine" in v})
        self.open = records[case]["share_open"]

    def errors(self, t, x):
        """Of a run's points (t rising from its first step, x at the nodes no source holds): own, lines, cubic."""
        t, x = np.concatenate([[0.0], t]), np.vstack([self.start, x])
        inside = self.t <= t[-1] * (1 + 1e-12)
        at, true = np.minimum(self.t[inside], t[-1]), self.x[inside]
        out = []
        for d, when in ((x[1:] - reference.read(self.t, self.x, self.corners, t[1:]), t[1:]), (reference.lines(t, x, at) - true, at), (reference.read(t, x, self.corners, at) - true, at)):
            out += reference.size(d, when)
        return out


def run(case, truth, ideas, settings, scale):
    with tempfile.TemporaryDirectory() as work:
        out = os.path.join(work, "w")
        done = subprocess.run([PROGRAM, "tran", case, f"ideas={ideas}", f"data={DATA}", f"scale={scale}", f"waveform={out}", *settings], capture_output=True, text=True)
        if done.returncode:
            return None
        result, w = json.loads(done.stdout), table(out)
    c = result["counts"]
    return {"scale": scale, "errors": truth.errors(w[:, 0], w[:, 1:][:, truth.columns]), **{k: c[k] for k in ("steps", "rejected", "iterations", "rounds", "evaluations", "value_evaluations", "factors", "solves")}}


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
    truth = Truth(case)
    jobs = [(rule, s) for rule in rules for s in SCALES]
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        done = list(pool.map(lambda j: run(case, truth, j[0][0], j[0][1], j[1]), jobs))
    curves = [done[k * len(SCALES):(k + 1) * len(SCALES)] for k in range(len(rules))]
    base = next(r for r in curves[0] if r and r["scale"] == 1)
    print(f"{case}: mV at the points of the run (worst, rms), along lines, along a cubic; the fine table leaves {100 * truth.open:.2f}% of ngspice's error open")
    for (ideas, settings), rows in zip(rules, curves):
        print(f"  {ideas or 'ngspice'} {' '.join(settings)}")
        for r in rows:
            if r:
                print(f"    scale {r['scale']:5g}: {r['steps']:5d} steps {r['rejected']:4d} rej {r['iterations']:6d} iters {r['rounds']:6d} rounds | " + " ".join(f"{e * 1e3:8.3f}" for e in r["errors"]))
        for term in ("steps", "factors", "iterations", "rounds"):
            if term == "steps" and not os.environ.get("STEPS"):
                continue
            if term == "rounds" and rows[0] and rows[0]["rounds"] == rows[0]["iterations"] or term == "factors" and rows[0] and rows[0]["factors"] == rows[0]["iterations"]:
                continue
            gains = []
            for k in range(6):
                (b, _), (w, mark) = work_at(curves[0], k, base["errors"][k], term), work_at(rows, k, base["errors"][k], term)
                gains.append((b / w if w else 0, mark))
            print(f"    fewer {term} at ngspice's error: " + ", ".join(f"{name} {g:.2f}{'' if m == '=' else m}" for name, (g, m) in zip(READINGS, gains)) + f" | least {min(g for g, _ in gains):.2f}")


if __name__ == "__main__":
    main()
