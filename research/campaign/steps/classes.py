#!/usr/bin/env python3
"""The class of a step rule at one setting: is it no worse than ngspice at its defaults on every case, and what does it save?

    TESTBED_DATA=<own folder> python3 classes.py <idea> [name=value ...] -- <case> ...

Both runs at scale 1, read against reference.py's references three ways (sweep.py). A case is `worse` when any of the six
errors is over ngspice's by more than twice what the reference itself leaves open there. Evaluation work counts an evaluation without partials
as 0.75 (prices.json).
"""
import os
import sys
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True
import sweep  # noqa: E402

at = sys.argv.index("--")
idea, settings, names = sys.argv[1], sys.argv[2:at], sys.argv[at + 1:]


def one(case):
    truth = sweep.Truth(case)
    return case, sweep.run(case, truth, "", [], 1), sweep.run(case, truth, idea, settings, 1), 2 * max(truth.resolution["resolution_worst"], truth.resolution["resolution_rms"])


bad = []
print(f"{idea} {' '.join(settings)}")
with ThreadPoolExecutor(os.cpu_count()) as pool:
    for case, base, mine, open_ in pool.map(one, names):
        if mine is None:
            print(f"  {case:24s} refused")
            bad.append(case)
            continue
        ratios = [m / b for m, b in zip(mine["errors"], base["errors"])]
        worse = bool(max(ratios) > 1 + open_)
        bad += [case] * worse
        work = lambda r: r["evaluations"] + .75 * r["value_evaluations"]
        print(f"  {case:24s} steps {base['steps']:5d} -> {mine['steps']:5d} (+{mine['rejected']} refused), factors {base['factors']:5d} -> {mine['factors']:5d} ({base['factors'] / mine['factors']:.2f}x), "
              f"evaluation work {work(base) / work(mine) if work(mine) else 1:.2f}x, solves {base['solves']} -> {mine['solves']} | error over ngspice's: own {ratios[0]:.2f} {ratios[1]:.2f}, lines {ratios[2]:.2f} {ratios[3]:.2f}, "
              f"cubic {ratios[4]:.2f} {ratios[5]:.2f} | {'WORSE' if worse else 'no worse'}", flush=True)
print("  class: " + ("worse on " + ", ".join(bad) if bad else "no worse"))
