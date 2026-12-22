#!/usr/bin/env python3
"""Transients on different grids judged against one more: ngspice at steps
of at most `compare.REFERENCE_STEP` with tolerances a tenth of its defaults.

Usage (from this directory, after `./build.sh`):
    python3 reference.py [<label>=<driver>]... [trtol=<x>]... <case>...

Runs each case (`compare.py list`) once on the fine ngspice, on ngspice, on
ngspice at each `trtol` (7 is its default: the bound on a step's truncation
error) and on each core driver (the release build when none is named). One
line a run: points; rejected; iterations; the worst error on the watched
nodes, its node and time; how far that edge is shifted and what is left of
the error once it is shifted back; the worst error where the reference moves
less than `FLAT`; the largest shift of an edge that swings over half the
supply and through it. `compare.py` asks `errors` for every transient whose
two grids differ. An error is read at a run's own accepted points, where it
holds an answer; the fine run is what is interpolated, over steps short
enough for a line.
"""
import os
import sys
import tempfile

FLAT = 1e9  # volts a second: 1 mV a picosecond
SHIFT_MAX = 30e-12
HALF = 0.6  # volts: half the supply, where a delay is read
POINTS = 3  # fewer of a run's points on an edge say nothing of its shift


def value_at(rows, times, at, column):
    """The value of `column` at time `at`, linearly between the rows around it."""
    low, high = 0, len(times) - 1
    while high - low > 1:
        middle = (low + high) // 2
        if times[middle] <= at:
            low = middle
        else:
            high = middle
    span = times[high] - times[low]
    theta = 0.0 if span == 0 else (at - times[low]) / span
    return rows[low][column] + theta * (rows[high][column] - rows[low][column])


def errors(fine, *grids):
    """Each grid's worst distance from the fine run over its own points: rows of
    the time, then the watched nodes, in one order in every table."""
    times = [row[0] for row in fine]
    return [max(abs(value_at(fine, times, row[0], k) - row[k]) for row in rows for k in range(1, len(row))) for rows in grids]


def edge_of(fine, times, at, column):
    """The span of the reference's swing around `at`: outwards while it moves the
    same way at over a twentieth of its steepest slope within `SHIFT_MAX`."""
    step = 1e-12
    slope = lambda t: (value_at(fine, times, t + step / 2, column) - value_at(fine, times, t - step / 2, column)) / step
    near = [slope(at + k * step) for k in range(-int(SHIFT_MAX / step), int(SHIFT_MAX / step) + 1)]
    steepest = max(near, key=abs)
    ends = []
    for way in (-step, step):
        t = at
        while times[0] < t < times[-1] and slope(t) * steepest > 0.05 * steepest * steepest:
            t += way
        ends.append(t)
    return ends


def shift_of(fine, times, rows, at, column):
    """The one shift of time (positive: the run is late) that brings the run's
    points on the edge around `at` closest to the reference, how many points
    the edge has, how far it swings, and the error left at `at` itself. No
    shift where the run has under `POINTS` points on the edge: a level is off."""
    first, last = edge_of(fine, times, at, column)
    swing = abs(value_at(fine, times, last, column) - value_at(fine, times, first, column))
    points = [(row[0], row[column]) for row in rows if first <= row[0] <= last or row[0] == at]
    squares = lambda shift: sum((value_at(fine, times, t - shift, column) - v) ** 2 for t, v in points)
    best = 0.0
    for width in (1e-12, 1e-13, 1e-14) if len(points) >= POINTS else ():
        reach = SHIFT_MAX if width == 1e-12 else 10 * width
        best = min((best + k * width for k in range(-round(reach / width), round(reach / width) + 1)), key=squares)
    left = next(v - value_at(fine, times, t - best, column) for t, v in points if t == at)
    return best, len(points), swing, left


def judged(fine, rows, names):
    """One run against the reference: the worst error with its place, its edge's shift, and the worst on the flat."""
    times = [row[0] for row in fine]
    worst, place, flat = 0.0, (0.0, 1), 0.0
    for row in rows:
        for k in range(1, len(row)):
            error = abs(value_at(fine, times, row[0], k) - row[k])
            if error > worst:
                worst, place = error, (row[0], k)
            slope = (value_at(fine, times, row[0] + 1e-12, k) - value_at(fine, times, row[0] - 1e-12, k)) / 2e-12
            if abs(slope) < FLAT:
                flat = max(flat, error)
    shift, count, swing, left = shift_of(fine, times, rows, *place)
    delays = []
    for k in range(1, len(names) + 1):
        for before, after in zip(fine, fine[1:]):
            if (before[k] < HALF) != (after[k] < HALF):
                at = min((row[0] for row in rows), key=lambda time: abs(time - after[0]))
                moved, points, height, _ = shift_of(fine, times, rows, at, k)
                if points >= POINTS and height >= HALF:
                    delays.append((moved, names[k - 1], after[0]))
    late, node, crossing = max(delays, key=lambda delay: abs(delay[0]), default=(0.0, "none", 0.0))
    edge = f"on a {swing * 1e3:.0f} mV swing shifted {shift * 1e12:+.2f} ps ({count} points)" if count >= POINTS else "level only"
    return (f"worst {worst * 1e3:.1f} mV at {names[place[1] - 1]}, {place[0] * 1e12:.1f} ps; {edge}, "
            f"{abs(left) * 1e3:.1f} mV left; flat {flat * 1e3:.1f} mV; "
            f"{len(delays)} edges shifted at most {late * 1e12:+.2f} ps ({node}, {crossing * 1e12:.0f} ps)")


def main():
    sys.dont_write_bytecode = True
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import compare
    names = [argument for argument in sys.argv[1:] if "=" not in argument]
    settings = [argument.split("=", 1) for argument in sys.argv[1:] if "=" in argument]
    drivers = {label: value for label, value in settings if label != "trtol"} or {"core": compare.DRIVER["release"]}
    if not names or any(name not in compare.CASES for name in names):
        sys.stderr.write(__doc__)
        return 2
    for name in names:
        with tempfile.TemporaryDirectory() as work:
            description = compare.CASES[name]()
            compare.watch_swinging(description, work, name)

            def ngspice(tag, fine=False, options=""):
                out = os.path.join(work, tag)
                deck = description.ngspice_deck(out, fine=fine).replace(".options klu", ".options klu" + options, 1)
                run = compare.run_ngspice(compare.NGSPICE, deck, work, f"{name}_{tag}")
                usage = run["rusage"]
                counts = [int(usage[field]) for field in ("Accepted timepoints", "Rejected timepoints", "Transient iterations")]
                return compare.ngspice_answers(description, run, out), counts

            fine, _ = ngspice("fine", fine=True)
            runs = [("ngspice", *ngspice("own"))]
            runs += [(f"ngspice trtol={value}", *ngspice(f"trtol{value}", options=f" trtol={value}")) for label, value in settings if label == "trtol"]
            for label, driver in drivers.items():
                compare.DRIVER[label] = driver
                core = compare.run_core(label, description.core_text(), work, name, 1)
                steps = core["steps"]
                runs.append((label, core["rows"], [core["points"], steps["rejected"], steps["iterations"]]))
            for label, rows, counts in runs:
                print(f"{name} | {label} | {'; '.join(str(value) for value in counts)} | {judged(fine, rows, description.watch)}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
