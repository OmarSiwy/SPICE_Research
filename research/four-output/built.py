#!/usr/bin/env python3
"""Line F of KILL.md on waves that `rules.py`'s runs left: the bend with and without the corners of the sources, by circuit and by harmonic, and by the rule's own error (the careful wave read at the run's points) as well as by the whole.
Usage: built.py <folder of waves, an npz a circuit: names, period, turns, c3200, c1600, s50, s100, s200, the last period's rows>    (needs numpy)"""
import collections
import glob
import math
import sys

import numpy as np

import rules

RULES = {"today": ("lines, 200", True), "corners": ("bend, integral", True), "none": ("bend, integral", False)}


def table(rows, period, rule, turns):
    how, knows = RULES[rule]
    return rules.harmonics(rows, period, how, turns if knows else np.array([-1.0]))[:, 1:]


def mean(values):
    return math.exp(sum(map(math.log, values)) / len(values))


if __name__ == "__main__":
    by_kind = collections.defaultdict(lambda: collections.defaultdict(list))
    rises = collections.Counter()
    asked = collections.Counter()
    print(f"{'circuit':34} steps | own: today    corners  none  | whole: today   corners  none  (over today's) | harmonics further, own, whole, of")
    for path in sorted(glob.glob(sys.argv[1] + "/*.npz")):
        held = np.load(path)
        period, turns, name, kind = float(held["period"]), held["turns"], str(held["name"]), str(held["kind"])
        fine = held["c3200"]
        truth = rules.harmonics(fine, period, "cubic, integral", turns)[:, 1:]
        coarse = rules.harmonics(held["c1600"], period, "cubic, integral", turns)[:, 1:]
        swings = abs(truth[1:]).max(axis=0) > 5e-4
        size = abs(truth[1:]).max(axis=0)[swings]
        sure = abs(coarse - truth)[:, swings] / size / 3
        if not swings.any():
            continue
        for steps in (50, 100, 200):
            rows = held[f"s{steps}"]
            exact = rules.curve(fine[:, 0], fine, rows[:, 0], turns)
            exact[:, 0] = rows[:, 0]
            line, counts = [], []
            for which, wave in (("own", exact), ("whole", rows)):
                errors = {rule: abs(table(wave, period, rule, turns) - truth)[:, swings] / size for rule in RULES}
                whole = {rule: float(np.median(np.sqrt((one**2).sum(axis=0)))) for rule, one in errors.items()}
                line += [f"{whole['today']:.2e}", *(f"{whole[rule] / whole['today']:8.3f}" for rule in ("corners", "none"))]
                for rule in ("corners", "none"):
                    if whole["today"] > 10 * float(np.median(sure.max(axis=0))):
                        by_kind[which, rule, steps][kind].append((whole[rule] / whole["today"], name))
                is_seen = np.maximum(errors["today"], errors["none"]) > np.maximum(1e-6, 3 * sure)
                further = is_seen & (errors["none"] > errors["today"] + 1e-5)
                asked[which] += int(is_seen.sum())
                rises[which] += int(further.sum())
                counts.append(int(further.sum()))
                if further.any() and which == "own":
                    counts.append(f"worst {float((errors['none'] - errors['today'])[further].max()):.1e}")
            print(f"{name:34} {steps:5} | " + "  ".join(line[:3]) + " | " + "  ".join(line[3:]) + " | ", *counts, int(is_seen.sum()))
    print("\ngeometric mean over kinds, over today's; the worst circuit")
    for (which, rule, steps), kinds in by_kind.items():
        worst = max(one for kind in kinds.values() for one in kind)
        print(f"{which:6} {rule:8} {steps:4}  {mean([mean([r for r, _ in kind]) for kind in kinds.values()]):.3f}  worst {worst[0]:.3f} {worst[1]}")
    print("harmonics further from the truth than today's by over 1e-5:", dict(rises), "of", dict(asked))
