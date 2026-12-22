#!/usr/bin/env python3
"""The class of a step rule at one setting: is it no worse than ngspice at its defaults on every case, and what does it save?

    TESTBED_DATA=<own folder> python3 classes.py <idea> [name=value ...] -- <case> ...

Both runs at scale 1. Errors against the fine run: at the run's own points and along lines, worst and root mean square. A
case is `worse` when any of the four is over ngspice's by more than 2%, the noise between equal runs on another grid of
bits. Prints a line a case and the class.
"""
import os
import sys
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True
import sweep  # noqa: E402

at = sys.argv.index("--")
idea, settings, names = sys.argv[1], sys.argv[2:at], sys.argv[at + 1:]


def one(case):
    folder = os.path.join(sweep.DATA, "cases", case)
    fine, start = sweep.table(folder + ".fine"), sweep.table(folder + ".ngspice")[:1]
    return case, sweep.run(case, fine, start, "", [], 1), sweep.run(case, fine, start, idea, settings, 1)


bad = []
print(f"{idea} {' '.join(settings)}")
with ThreadPoolExecutor(os.cpu_count()) as pool:
    for case, base, mine in pool.map(one, names):
        if mine is None:
            print(f"  {case:24s} refused")
            bad.append(case)
            continue
        ratios = [m / b for m, b in zip(mine["errors"], base["errors"])]
        worse = bool(max(ratios[:4]) > 1.02)
        bad += [case] * worse
        print(f"  {case:24s} iterations {base['iterations']:6d} -> {mine['iterations']:6d} ({base['iterations'] / mine['iterations']:.2f}x), steps {base['steps']:5d} -> {mine['steps']:5d}, rejected {mine['rejected']:4d}, "
              f"error over ngspice's: own {ratios[0]:.2f} {ratios[1]:.2f}, lines {ratios[2]:.2f} {ratios[3]:.2f} | {'WORSE' if worse else 'no worse'}", flush=True)
print("  class: " + ("worse on " + ", ".join(bad) if bad else "no worse"))
