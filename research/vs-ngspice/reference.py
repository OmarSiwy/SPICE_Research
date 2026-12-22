#!/usr/bin/env python3
"""Two transients on different grids judged against a third: ngspice at steps
of at most `compare.REFERENCE_STEP` with tolerances a tenth of its defaults.

Usage (from this directory, after `./build.sh`):
    python3 reference.py <case>...

Runs each case (`compare.py list`) once on ngspice, on the core and on the
fine ngspice, and prints each simulator's worst error on the watched nodes.
`compare.py` asks `errors` for every transient whose two grids differ. An
error is read at a simulator's own accepted points, where it holds an answer;
the fine run is what is interpolated, over steps short enough for a line.
"""
import os
import sys
import tempfile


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


def main():
    sys.dont_write_bytecode = True
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import compare
    if len(sys.argv) < 2 or any(name not in compare.CASES for name in sys.argv[1:]):
        sys.stderr.write(__doc__)
        return 2
    for name in sys.argv[1:]:
        with tempfile.TemporaryDirectory() as work:
            description = compare.CASES[name]()
            compare.watch_swinging(description, work, name)
            tables = []
            for fine in (False, True):
                out = os.path.join(work, f"{name}.{fine}")
                run = compare.run_ngspice(compare.NGSPICE, description.ngspice_deck(out, fine=fine), work, f"{name}_{fine}")
                tables.append(compare.ngspice_answers(description, run, out))
            core = compare.run_core("release", description.core_text(), work, name, 1)["rows"]
            ngspice, ours = errors(tables[1], tables[0], core)
            print(f"{name}: worst error on {len(description.watch)} nodes over {len(tables[1])} reference points: "
                  f"ngspice {ngspice:.2e} V ({len(tables[0])} points), core {ours:.2e} V ({len(core)} points)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
