#!/usr/bin/env python3
"""Two builds of the core back to back in many short pairs: whole runs of a
case, the ratio of each pair, and what the pairs say. The method of
`research/campaign/matrix/pairs.py`, for the core's own driver.

    /home/claude/work/build/timed.sh python3 -I pairs.py <pairs> <case>[,<case>...] <threads>[,<threads>] <old vs-driver> <new vs-driver> [name=value ...]

A machine whose speed drifts slows both of a pair; the order turns from pair
to pair. Under a ratio (new over old) stands the 95% interval of its median,
from the order statistics (for 25 pairs the 8th and the 18th), which assumes
nothing of the noise but that pairs are independent.
"""
import math
import os
import statistics
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)  # `-I` leaves the script's own folder out
sys.dont_write_bytecode = True
import compare  # noqa: E402


def interval(values):
    """The narrowest pair of equal ranks whose chance of holding the median is at least 95%."""
    n, ordered = len(values), sorted(values)
    low = 0
    while 1 - 2 * sum(math.comb(n, k) for k in range(low + 2)) / 2 ** n >= 0.95:
        low += 1
    return ordered[low], ordered[n - 1 - low]


def main():
    if len(sys.argv) < 6 or int(sys.argv[1]) < 6:
        sys.stderr.write(__doc__)
        return 2
    pairs, cases, threads = int(sys.argv[1]), sys.argv[2].split(","), [int(n) for n in sys.argv[3].split(",")]
    compare.DRIVER = {"old": sys.argv[4], "new": sys.argv[5]}
    pins = tuple(sys.argv[6:])
    print(f"{compare.machine()['cpu']}; load {os.getloadavg()[0]:.2f}; {pairs} pairs", flush=True)
    for name in cases:
        description = compare.CASES[name]()
        with tempfile.TemporaryDirectory() as work:
            compare.watch_swinging(description, work, name)
            text = description.core_text()
            for n in threads:
                took, last = {"old": [], "new": []}, {}
                for k in range(pairs):
                    for build in ("old", "new") if k % 2 == 0 else ("new", "old"):
                        last[build] = compare.run_core(build, text, work, name, n, pins=pins)
                        took[build].append(last[build]["run_ns"][0] / 1e6)
                ratios = [b / a for a, b in zip(took["old"], took["new"])]
                low, high = interval(ratios)
                same = all(last["old"].get(key) == last["new"].get(key) for key in ("rows", "steps", "iterations"))
                print(f"{name}, {n} thread(s): old {statistics.median(took['old']):.1f}, new {statistics.median(took['new']):.1f} ms;"
                      f" new/old {statistics.median(ratios):.4f} ({low:.4f} to {high:.4f}), least/least {min(took['new']) / min(took['old']):.4f};"
                      f" {'same bytes, steps and iterations' if same else 'OTHER ANSWERS'}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
