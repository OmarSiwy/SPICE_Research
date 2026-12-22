#!/usr/bin/env python3
"""The accuracy class of an idea (CAMPAIGN.md, 22 Dec 11:45), case by case, with its counts.

    classes.py <id>[+<id>] [name=value ...] --on <group or case> ... [--full] [--scales 1,0.5,2]

`added`: the distance of the published points from the converged solution of the same steps (ci-converged), over its limit:
the larger of ngspice's own such distance and 1% of ngspice's error against the fine run. Worst node and time, and rms.
`total`: the error against the fine run over ngspice's; it decides only where the idea moves the grid (marked `grid`).
A number over 1 in what decides makes the idea `worse`."""
import argparse
import json
import math
import os
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

import numpy as np

sys.dont_write_bytecode = True
import own  # noqa: E402
import cases  # noqa: E402
import price  # noqa: E402
import testbed  # noqa: E402

parser = argparse.ArgumentParser(usage=__doc__)
parser.add_argument("ids")
parser.add_argument("options", nargs="*")
parser.add_argument("--on", nargs="+", default=["quiet", "busy", "gain", "break"])
parser.add_argument("--full", action="store_true")
parser.add_argument("--scales", default="1")
parser.add_argument("--moved", type=float, default=.005, help="allowance on the total where the grid moved: the fine run's resolution")
a = parser.parse_args()
cases.GROUPS.update(own.GROUPS)
groups = cases.GROUPS
names = list(dict.fromkeys(c for g in a.on for c in (groups[g][1 if a.full else 0] if g in groups else [g])))
own.need(names)
testbed.build()
own.keep_baselines()
prices, ideas, setting = price.Prices(), tuple(i for i in a.ids.split("+") if i), dict(o.split("=", 1) for o in a.options)


def table(path):
    with open(path, "rb") as file:
        rows, columns = np.fromfile(file, np.int64, 2)
        return np.fromfile(file).reshape(rows, columns + 1)


def with_added(case, who, options):
    """One run, the steps it took, and the distance of its points from those steps solved to rounding."""
    kept = None
    if not who:                                        # ngspice's own: kept on disk like its counts
        kept = own.baseline_path("added", case, options)
        if os.path.exists(kept):
            return json.load(open(kept))
    with tempfile.TemporaryDirectory() as work:
        grid, wave, solved = (os.path.join(work, n) for n in ("grid", "wave", "solved"))
        try:
            result = testbed.run("tran", case, who + ("ci-log",), prices, grid=grid, waveform=wave, **options)
            points = table(wave)
            taken = {}
            for line in open(grid):
                time, h, order = line.split()
                taken[time] = (h, order)
            with open(grid, "w") as file:              # an accepted solve may still be refused by the truncation test
                for time in points[:, 0]:
                    file.write(f"{time:.17g} " + " ".join(taken[f"{time:.17g}"]) + "\n")
            tolerances = {k: v for k, v in options.items() if k in ("scale",)}
            testbed.run("tran", case, ("ci-converged",), None, grid=grid, waveform=solved, **tolerances)
        except testbed.Refused as why:
            return {"refused": str(why)}
        away = points[:, 1:] - table(solved)[:, 1:]
        h = np.array([float(line.split()[1]) for line in open(grid)])
        result["added"] = {"worst": float(np.abs(away).max()), "rms": float(np.sqrt((h[:, None] * away ** 2).sum() / h.sum() / away.shape[1]))}
        result["times"] = points[:, 0].tolist()
    if kept:
        json.dump(result, open(kept, "w"))
    return result


print(f"{'+'.join(ideas)} {' '.join(a.options)}\n{'case':16s} scale | iterations a step | fewer: rounds iters evals factors solves entries | added/limit: worst  rms | total: worst  rms | notes")
worse, total = [], {}
for scale in (float(s) for s in a.scales.split(",")):
    with ThreadPoolExecutor(2) as pool:
        runs = list(pool.map(lambda job: with_added(*job), [(c, who, {**(setting if who else {}), "scale": scale}) for c in names for who in ((), ideas)]))
    for k, case in enumerate(names):
        base, idea = runs[2 * k], runs[2 * k + 1]
        if "refused" in idea or "refused" in base:
            print(f"{case:16s} {scale:5g} | refused: {idea.get('refused')} (ngspice: {base.get('refused')})")
            worse.append(case)
            continue
        b, i = base["counts"], idea["counts"]
        ratio = lambda t: testbed.ratio(b[t], i[t])
        moved = len(base["times"]) != len(idea["times"]) or max(abs(x - y) for x, y in zip(base["times"], idea["times"])) > 1e-6 * max(base["times"]) / len(base["times"])
        added = {n: idea["added"][n] / max(base["added"][n], .01 * base["error"][n]) for n in ("worst", "rms")}
        whole = {n: idea["error"][n] / base["error"][n] for n in ("worst", "rms")}
        bad = max(whole.values()) > 1 + a.moved if moved else max(added.values()) > 1.0005
        if bad:
            worse.append(case)
        evaluations = testbed.ratio(b["evaluations"] + .75 * b["value_evaluations"], i["evaluations"] + .75 * i["value_evaluations"])
        fewer = [ratio("rounds"), ratio("iterations"), evaluations, ratio("factors"), ratio("solves"), ratio("solve_entries")]
        for t, v in zip(("rounds", "iterations", "evaluations", "factors", "solves", "entries"), fewer):
            total.setdefault(t, []).append(v)
        notes = " ".join(f"{n}={v:g}" for n, v in idea["notes"].items() if n != "levels")
        print(f"{case:16s} {scale:5g} | {b['iterations'] / b['steps']:6.2f} {i['iterations'] / i['steps']:8.2f}  | " + " ".join(f"{v:6.2f}" for v in fewer) +
              f" | {added['worst']:12.3f} {added['rms']:8.3f} | {whole['worst']:7.4f} {whole['rms']:7.4f} | {'WORSE ' if bad else ''}{'grid ' if moved else ''}{notes}", flush=True)
print("geometric mean: " + " ".join(f"{t} {math.exp(sum(math.log(v) for v in vs) / len(vs)):.2f}" for t, vs in total.items() if all(0 < v < math.inf for v in vs)))
print("class: " + ("worse on " + ", ".join(dict.fromkeys(worse)) if worse else "no worse on every case run"))
