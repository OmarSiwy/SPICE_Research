#!/usr/bin/env python3
"""Whether one build of the core is as near the truth as another on a case,
under settings of both: the truth from `truth.py`, the distance of each.

Usage: python3 -I nearer.py <old vs-driver> <new vs-driver> <case> [name=value ...]
The truth is refined with the new build and ngspice at the trapezoid's own
settings: an answer at a step of zero has no method. The old build's distance
is read against the same curve.
"""
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)  # `-I` leaves the script's own folder out
sys.dont_write_bytecode = True
import compare  # noqa: E402
import exact  # noqa: E402
import truth  # noqa: E402


def main():
    if len(sys.argv) < 4 or sys.argv[3] not in compare.CASES:
        sys.stderr.write(__doc__)
        return 2
    old, new, name, *pins = sys.argv[1:]
    compare.DRIVER = {"old": old, "new": new, "release": new}
    description = compare.CASES[name]()
    with tempfile.TemporaryDirectory() as work:
        compare.watch_swinging(description, work, name)
        curve, sure = truth.truth(name, description, work, say=lambda text: print(text, flush=True))
        print(f"{name}: the truth is known to {sure['uncertainty']:.3e} V; the two simulators {sure['apart']:.3e} V apart", flush=True)
        far = {}
        for build in ("old", "new"):
            run = compare.run_core(build, description.core_text(), work, "asked", 1, pins=tuple(pins))
            far[build] = truth.distance(curve, truth.Curve(run["rows"], exact.corners(description)))
            print(f"{name} {' '.join(pins)} {build}: worst {far[build][0]:.9e} V, root mean square {far[build][1]:.9e} V", flush=True)
        for k, what in enumerate(("worst", "root mean square")):
            print(f"new over old, {what}: 1 {(far['new'][k] - far['old'][k]) / far['old'][k]:+.2e}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
