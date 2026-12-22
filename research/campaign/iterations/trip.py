#!/usr/bin/env python3
"""The shortest word line pulse that still writes `latch_trip`, by halving, at ngspice's defaults and in its fine run."""
import sys
import tempfile

sys.dont_write_bytecode = True
import own  # noqa: E402
import cases  # noqa: E402
import compare  # noqa: E402


def written(width, fine):
    d = own.latch_trip(width)
    d.watch = ["q"]
    with tempfile.TemporaryDirectory() as work:
        compare.run_ngspice(compare.NGSPICE, d.ngspice_deck(work + "/out", fine=fine), work, "x")
        return float(open(work + "/out").read().split()[-1]) < .6


for fine in (False, True):
    low, high = 1e-12, 900e-12
    assert written(high, fine) and not written(low, fine)
    while high - low > 1e-15:
        middle = (low + high) / 2
        low, high = (low, middle) if written(middle, fine) else (middle, high)
    print("fine" if fine else "defaults", f"{high:.6g}")
