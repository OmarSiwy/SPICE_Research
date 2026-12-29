#!/usr/bin/env python3
"""Line F of KILL.md on waves that `rules.py`'s runs left: the bend with and without the corners of the sources, by circuit and by harmonic, and by the rule's own error (the careful wave read at the run's points) as well as by the whole.
Usage: built.py <folder of waves, an npz a circuit: names, period, turns, c3200, c1600, s50, s100, s200, the last period's rows>    (needs numpy)"""
import collections
import glob
import math
import sys

import numpy as np

import rules

RULES = {"today": ("lines, 200", True), "corners": ("bend, integral", True), "none": ("bend, integral", False), "held": ("bend, integral", False)}
STEPWISE = rules.bends


def by_point(time, values, _):
    """A curvature a step: the mean of those at its two points, of which one counts where a neighbour has the same sign and a quarter of its size."""
    h = np.diff(time)
    d = np.diff(values, axis=0) / h[:, None]
    at = np.zeros((len(time) + 2, values.shape[1]))
    at[2:-2] = 2 * np.diff(d, axis=0) / (h[:-1] + h[1:])[:, None]
    own = at[1:-1]
    counts = np.zeros(own.shape, bool)
    for other in (at[:-2], at[2:]):
        counts |= (own * other > 0) & (4 * abs(other) >= abs(own))
    own = np.where(counts, own, 0.0)
    return (own[:-1] + own[1:]) / np.maximum(1, counts[:-1].astype(int) + counts[1:])


def table(rows, period, rule, turns):
    how, knows = RULES[rule]
    rules.bends = by_point if rule == "held" else STEPWISE
    return rules.harmonics(rows, period, how, turns if knows else np.array([-1.0]))[:, 1:]


def mean(values):
    return math.exp(sum(map(math.log, values)) / len(values))


if __name__ == "__main__":
    by_kind = collections.defaultdict(lambda: collections.defaultdict(list))
    nodes = collections.defaultdict(lambda: (0.0, ""))
    rises = collections.Counter()
    asked = collections.Counter()
    print(f"{'circuit':34} steps | own: today    corners  none      held  | whole: today   corners  none      held  (over today's) | harmonics further, own and whole")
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
                line += [f"{whole['today']:.2e}", *(f"{whole[rule] / whole['today']:8.3f}" for rule in ("corners", "none", "held"))]
                for rule in ("corners", "none", "held"):
                    if whole["today"] > 10 * float(np.median(sure.max(axis=0))):
                        by_kind[which, rule, steps][kind].append((whole[rule] / whole["today"], name))
                tables = {rule: np.sqrt((one**2).sum(axis=0)) for rule, one in errors.items()}
                is_sure = tables["today"] > 10 * sure.max(axis=0)
                for rule in ("corners", "none", "held"):
                    is_seen = np.maximum(errors["today"], errors[rule]) > np.maximum(1e-6, 3 * sure)
                    further = is_seen & (errors[rule] > errors["today"] + 1e-5)
                    asked[which, rule, steps] += int(is_seen.sum())
                    rises[which, rule, steps] += int(further.sum())
                    counts.append(int(further.sum()))
                    if is_sure.any():
                        nodes[which, rule, steps] = max(nodes[which, rule, steps], (float((tables[rule] / tables["today"])[is_sure].max()), name))
            print(f"{name:34} {steps:5} | " + "  ".join(line[:4]) + " | " + "  ".join(line[4:]) + " | ", *counts)
    print("\ngeometric mean over kinds, over today's; the worst circuit")
    for (which, rule, steps), kinds in by_kind.items():
        worst = max(one for kind in kinds.values() for one in kind)
        print(f"{which:6} {rule:8} {steps:4}  {mean([mean([r for r, _ in kind]) for kind in kinds.values()]):.4f}  worst {worst[0]:.3f} {worst[1]:24}; worst node's table {nodes[which, rule, steps][0]:.3f} {nodes[which, rule, steps][1]:24}; harmonics further {rises[which, rule, steps]} of {asked[which, rule, steps]}")
