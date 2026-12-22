#!/usr/bin/env python3
"""c-ros3p beside a cheap linear part (Y5c), as error at equal time.

    TESTBED_DATA=... TESTBED_PROGRAM=<a testbed that holds Y5c> python3 beside.py <case> ...

The rival is ngspice's own rule with ce-publish, its longest step shortened (longest_step_scale) until it costs what c-ros3p
costs; its error there is read between two scales. Both sides use the same linear solver: the exact factor, then Y5c at its
taken stop (share=1e-5 relative=1; c-ros3p at the stop of the rule below). Time is one core's, priced from counts: prices.json, and for the held f32 factor
0.05 ns a product of the factor, 0.5 ns an entry of a sweep or of the matrix, 0.25 ns a vector entry (from the matrix batch's
measured rows). Errors are read as sweep.py reads them, against the fine table.

Lines, committed before the first run of the pair (2026-12-22 14:27):
  speed     c-ros3p with Y5c costs 1.3x less than ngspice's rule with ce-publish and Y5c on logic_10k and on the layouts,
            no worse than ngspice. Under that it is no speed idea for large circuits.
  accuracy  at equal time its worst and its rms error (the worse of the three readings each) are both under half the
            rival's on at least three quarters of the cases, and on logic_10k. Then it stays as the choice for users who
            want accuracy. The setting is c-ros3p's committed one.
"""
import json
import math
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

import numpy as np

from reference import DATA, PROGRAM, table
from sweep import Truth

HERE = os.path.dirname(os.path.abspath(__file__))
P = {k: v["value"] for k, v in json.load(open(os.path.join(HERE, "..", "..", "testbed", "prices.json"))).items() if isinstance(v, dict) and "value" in v}
STOP = ["share=1e-5", "relative=1"]
OURS = ["share=1e-4", "relative=1"]       # by the rule above: 1e-3 grows logic_1k's rms error by 11.6%, 1e-4 none by over 1.1%
SCALES = (1.4, 1, .7, .5, .35, .25)


def priced(c, held):
    """ms on one core: evaluation, and the linear part with assembly."""
    evaluation = c["evaluations"] * P["evaluation"] + c["value_evaluations"] * P["value_evaluation"]
    linear = c["assembled"] * P["stamp"]
    if held:
        linear += c["factor_pairs"] * .00005 + (c["solve_entries"] + c["product_entries"]) * .0005 + c["vector_entries"] * .00025
    else:
        linear += c["factor_pairs"] * P["factor_pair"] + c["factor_entries"] * P["factor_entry"] + c["solve_entries"] * P["solve_entry"]
    return evaluation / 1e3, linear / 1e3


def run(case, truth, ideas, settings):
    with tempfile.TemporaryDirectory() as work:
        out = os.path.join(work, "w")
        done = subprocess.run([PROGRAM, "tran", case, f"ideas={ideas}", f"data={DATA}", f"waveform={out}", *settings], capture_output=True, text=True)
        if done.returncode:
            return done.stderr.strip()[-100:]
        c, w = json.loads(done.stdout)["counts"], table(out)
    e = truth.errors(w[:, 0], w[:, 1:][:, truth.columns])
    return c, priced(c, "Y5c" in ideas), (max(e[0::2]) * 1e3, max(e[1::2]) * 1e3)


def at(points, time):
    """The error that a time buys, between two scales, both logarithmic; the slope of the last two beyond them."""
    points = sorted(points)
    k = min(max(np.searchsorted([t for t, _ in points], time), 1), len(points) - 1)
    (t0, e0), (t1, e1) = points[k - 1], points[k]
    return math.exp(math.log(e0) + (math.log(time) - math.log(t0)) / (math.log(t1) - math.log(t0)) * (math.log(e1) - math.log(e0)))


def stops(cases):
    for case in cases:
        truth = Truth(case)
        exact = run(case, truth, "c-ros3p", [])
        print(f"{case}: exact factor {exact[2][0]:.3f} {exact[2][1]:.4f} mV", flush=True)
        for share in ("1e-2", "1e-3", "1e-4", "1e-5"):
            r = run(case, truth, "c-ros3p,Y5c", [f"share={share}", "relative=1"])
            print(f"  share={share} " + (r if isinstance(r, str) else f"{r[0]['steps']} steps, {r[0]['solves'] / r[0]['iterations'] / 3:.2f} sweeps a solve, {r[1][0]:.1f} + {r[1][1]:.1f} ms | error over the exact factor's: worst {r[2][0] / exact[2][0]:.3f} rms {r[2][1] / exact[2][1]:.3f}"), flush=True)


def main():
    if sys.argv[1:2] == ["--stops"]:
        return stops(sys.argv[2:])
    for case in sys.argv[1:]:
        truth = Truth(case)
        jobs = [("", [])]
        for held in (False, True):
            tail, stop = (",Y5c", STOP) if held else ("", [])
            jobs += [("ce-publish" + tail, [f"longest_step_scale={s}"] + stop) for s in SCALES] + [("c-ros3p" + tail, OURS if held else [])]
        with ThreadPoolExecutor(int(os.environ.get("JOBS", 1))) as pool:
            done = list(pool.map(lambda j: run(case, truth, *j), jobs))
        print(f"{case}: the fine table leaves {100 * truth.open:.2f}% open", flush=True)
        for (ideas, settings), r in zip(jobs, done):
            if isinstance(r, str):
                print(f"  {ideas:16s} {' '.join(settings):40s} {r}")
                continue
            c, (e, l), (worst, rms) = r
            print(f"  {ideas or 'ngspice':16s} {' '.join(settings):48s} {c['steps']:5d} steps {c['iterations']:5d} systems {c['factors']:5d} factors {c['solves']:6d} solves | {e:8.2f} + {l:8.2f} ms | {worst:8.3f} {rms:8.4f} mV")
        for start, name in ((1, "exact factor"), (2 + len(SCALES), "Y5c")):
            rival, ours = done[start:start + len(SCALES)], done[start + len(SCALES)]
            if isinstance(ours, str) or any(isinstance(r, str) for r in rival):
                continue
            time = sum(ours[1])
            here = [at([(sum(r[1]), r[2][k]) for r in rival], time) for k in (0, 1)]
            print(f"  {name:12s} time at the committed setting {sum(rival[SCALES.index(1)][1]) / time:.2f}x less; at equal time ({time:.1f} ms) error {ours[2][0]:.3f} against {here[0]:.3f} worst ({here[0] / ours[2][0]:.1f}x), {ours[2][1]:.4f} against {here[1]:.4f} rms ({here[1] / ours[2][1]:.1f}x)", flush=True)


if __name__ == "__main__":
    main()
