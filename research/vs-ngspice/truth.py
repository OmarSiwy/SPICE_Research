#!/usr/bin/env python3
"""What a transient's answer is, from both simulators and neither's defaults:
a case in; its waveform on the watched nodes and how sure it is out.

Each simulator runs with its steps capped at 1, 1/2, 1/4 and 1/8 ps, Newton
solved far below its defaults and the truncation test off, so that the cap
alone sets the grid. The trapezoid errs as the square of the step, so two
runs give the answer at a step of zero (Richardson), and two such answers
say how sure that is. The two simulators share neither loop nor solver nor
model code; the truth is the mean of their two answers, and its uncertainty
the largest of their distance and each one's own. A case where that is over a
tenth of ngspice's error is unresolved.

Every waveform is read by a cubic through four of its points on one side of
every corner of the sources: a derivative jumps at a corner, so no cubic
crosses one. A corner itself is a point of every run.

Usage (after `./build.sh`): python3 truth.py <case>...
"""
import os
import sys
import tempfile
import time

import numpy as np

import exact

CAPS = (1e-12, 5e-13, 2.5e-13, 1.25e-13)
# Newton's voltage and current floors, tightest first: rounding of C/h stops the tightest on some circuits.
FLOORS = ((1e-12, 1e-15), (1e-12, 1e-14), (1e-11, 1e-13), (1e-10, 1e-12))
RESOLVED = 0.1
# A run at a floor its rounding cannot reach rejects steps for ever: past this many times
# the seconds of the last run, whose steps were twice as long, the next floor is tried.
PATIENCE = 10


class Curve:
    """A waveform: rows of the time, then the nodes, cut at the sources' corners."""

    def __init__(self, rows, corners):
        rows = np.asarray(rows, dtype=float)
        keep = np.concatenate([[True], np.diff(rows[:, 0]) > 0])
        self.times, self.values = rows[keep, 0], rows[keep, 1:]
        # The first point at or past each corner, to a millionth of a picosecond.
        self.cuts = np.unique(np.searchsorted(self.times, np.asarray(corners) - 1e-18))
        self.cuts = np.unique(np.concatenate([[0], self.cuts, [len(self.times) - 1]]).clip(0, len(self.times) - 1))
        self.corners = np.asarray(corners)

    def at(self, times, slope=False):
        """The nodes at `times` (or their slopes): one row a time."""
        times = np.asarray(times, dtype=float)
        piece = np.clip(np.searchsorted(self.times[self.cuts], times + 1e-18, side="right") - 1, 0, len(self.cuts) - 2)
        first, last = self.cuts[piece], self.cuts[piece + 1]
        left = np.clip(np.searchsorted(self.times, times, side="right") - 2, first, np.maximum(first, last - 3))
        count = np.minimum(4, last - first + 1)
        out = np.zeros((len(times), self.values.shape[1]))
        for width in np.unique(count):
            rows = np.flatnonzero(count == width)
            index = left[rows, None] + np.arange(width)
            knots = self.times[index]
            weights = np.zeros_like(knots)
            for a in range(width):
                others = [b for b in range(width) if b != a]
                scale = np.prod([knots[:, a] - knots[:, b] for b in others], axis=0)
                gaps = [times[rows] - knots[:, b] for b in others]
                if slope:
                    top = sum(np.prod([gap for k, gap in enumerate(gaps) if k != out_], axis=0) if width > 2 else np.ones(len(rows)) for out_ in range(len(gaps)))
                else:
                    top = np.prod(gaps, axis=0)
                weights[:, a] = top / scale
            out[rows] = np.einsum("ij,ijk->ik", weights, self.values[index])
        return out


def distance(curve, other):
    """`other`'s points from `curve`: the worst, and the root mean square over time."""
    error = other.values - curve.at(other.times)
    return np.abs(error).max(), rms(other.times, error)


def rms(times, error):
    """The root mean square of `error` over time and nodes, so that a grid of short steps weighs no more."""
    square = (error ** 2).mean(axis=1)
    return float(np.sqrt(np.trapezoid(square, times) / (times[-1] - times[0])))


def extrapolated(coarse, fine):
    """The answer at a step of zero, at the fine run's points."""
    values = fine.values + (fine.values - coarse.at(fine.times)) / 3
    return Curve(np.column_stack([fine.times, values]), fine.corners)


def refined(name, description, work, simulator, cap, patience=None):
    """One run with its step capped at `cap` and Newton as tight as rounding lets it, and the floor it took.
    The core gets `patience` seconds a floor."""
    import compare
    end = description.analysis[2]
    corners = exact.corners(description)
    for volts, amperes in FLOORS:
        tag = f"{name}.{simulator}.{cap:g}"
        if simulator == "ngspice":
            out = os.path.join(work, tag)
            options = f" reltol=1e-9 vntol={volts} abstol={amperes} chgtol=1e-20 trtol=1e9 itl4=200"
            run = compare.run_ngspice(compare.NGSPICE, description.ngspice_deck(out, options=options, step_max=cap), work, tag)
            rows = compare.ngspice_answers(description, run, out)
        else:
            pins = [f"accuracy.{key}={value}" for key, value in dict(reltol=1e-9, vntol=volts, abstol=amperes, chgtol=1e-20, trtol=1e9, itl1=1000, itl4=200).items()]
            run = compare.run_core("release", description.core_text(step_max=cap), work, f"{tag}.{volts:g}.{amperes:g}", 1, pins=pins, seconds=patience)
            if run["status"] != "complete":
                continue
            rows = run["rows"]
        if rows and rows[-1][0] >= end * (1 - 1e-9):
            return Curve(rows, corners), volts
    raise SystemExit(f"{name}: {simulator} finishes at no floor with steps of {cap:g} s")


def alone(name, description, work, simulator, caps=CAPS, say=lambda text: None):
    """One simulator's answer at a step of zero and how far the last halving moved it."""
    runs = []
    patience = None
    for cap in caps:
        started = time.monotonic()
        curve, floor = refined(name, description, work, simulator, cap, patience)
        patience = max(30.0, PATIENCE * (time.monotonic() - started))
        moved = f", moved {distance(curve, runs[-1])[0] * 1e6:.2f} uV" if runs else ""
        say(f"{name} {simulator} {cap * 1e12:g} ps: {len(curve.times)} points, floor {floor:g} V{moved}")
        runs.append(curve)
    answers = [extrapolated(coarse, fine) for coarse, fine in zip(runs, runs[1:])]
    return answers[-1], distance(answers[-1], answers[-2])[0]


def truth(name, description, work, caps=CAPS, say=lambda text: None):
    """The truth's curve and a dictionary of what bounds it, in volts: each
    simulator's own uncertainty and their distance."""
    first, own_first = alone(name, description, work, "ngspice", caps, say)
    second, own_second = alone(name, description, work, "core", caps, say)
    apart = distance(first, second)[0]
    mean = Curve(np.column_stack([first.times, (first.values + second.at(first.times)) / 2]), first.corners)
    return mean, {"ngspice": own_first, "core": own_second, "apart": apart, "uncertainty": max(own_first, own_second, apart)}


def main():
    sys.dont_write_bytecode = True
    import compare
    if len(sys.argv) < 2 or any(name not in compare.CASES for name in sys.argv[1:]):
        sys.stderr.write(__doc__)
        return 2
    for name in sys.argv[1:]:
        with tempfile.TemporaryDirectory() as work:
            description = compare.CASES[name]()
            compare.watch_swinging(description, work, name)
            _, sure = truth(name, description, work, say=lambda text: print(text, flush=True))
            print(f"{name}: " + ", ".join(f"{key} {value * 1e6:.3f} uV" for key, value in sure.items()), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
