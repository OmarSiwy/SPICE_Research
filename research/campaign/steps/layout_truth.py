#!/usr/bin/env python3
"""An extracted layout as a case for beside.py: its deck, ngspice's own run, and the truth to judge both by.

    MATRIX_DATA=$TESTBED_DATA python3 layout_truth.py <name> ...      then: python3 beside.py <name> ...

The deck, its start and the stock run are the matrix batch's (designs.py, settle.py, stock.py). The truth is ngspice with
steps of at most 1/2 ps and tight tolerances. What it leaves open is measured: the trapezoid's error falls four times from a
run at 1 ps to it, so a third of their distance, over ngspice's own error.
"""
import json
import os
import subprocess
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
MATRIX = os.path.join(HERE, "..", "matrix")
sys.dont_write_bytecode = True
sys.path[:0] = [HERE, MATRIX, os.path.join(HERE, "..", "..", "testbed"), os.path.join(HERE, "..", "..", "vs-ngspice")]
import reference  # noqa: E402  (first: vs-ngspice has a module of that name)
import cases  # noqa: E402
import compare  # noqa: E402
import settle  # noqa: E402
import stock  # noqa: E402

DATA = settle.DATA


def fine(name, start, cap):
    nodes = []
    with tempfile.TemporaryDirectory(dir=DATA) as work:
        out = os.path.join(work, "out")
        text = stock.deck(name, start, None, True, out, nodes).replace(" 0 1e-12 uic", f" 0 {cap!r} uic").replace("reltol=1e-4 vntol=1e-7", "reltol=1e-6 vntol=1e-9 abstol=1e-13")
        assert repr(cap) in text and "vntol=1e-9" in text
        text, files = cases.in_parts(text, out, nodes)
        path = os.path.join(work, "deck.cir")
        open(path, "w").write(text)
        subprocess.run([compare.NGSPICE, "-b", path], capture_output=True, text=True, cwd=work, env={**os.environ, "OMP_NUM_THREADS": "1"})
        return cases.read_parts(files)


def main():
    build = os.path.join(DATA, "testbed-build")
    if not os.path.exists(build):
        os.symlink(os.path.join(DATA, "build"), build)
    for name in sys.argv[1:]:
        for tool in ("designs", "settle", "stock"):
            subprocess.run([sys.executable, "-I", os.path.join(MATRIX, tool + ".py"), name], check=True)
        start = stock.start_of(name)
        coarse, best = (fine(name, start, cap) for cap in (1e-12, .5e-12))
        assert min(coarse[-1, 0], best[-1, 0]) > .999e-9, "ngspice stopped early"
        settle.table(os.path.join(DATA, "cases", name + ".fine"), best)
        columns, corners, _ = reference.deck(name)
        stocked = reference.table(os.path.join(DATA, "cases", name + ".ngspice"))[1:]
        at = lambda run: np.abs(run[1:, 1:][:, columns] - reference.read(best[:, 0], best[:, 1:][:, columns], corners, run[1:, 0])).max()
        record = {"cap_ps": .5, "points": len(best), "ngspice_mV": float(at(stocked)) * 1e3, "share_open": float(at(coarse) / 3 / at(stocked))}
        path = os.path.join(HERE, "cases.json")
        known = json.load(open(path))
        known[name] = {"files": {}, "fine": record}
        json.dump(known, open(path, "w"), indent=1, sort_keys=True)
        print(name, record, flush=True)


if __name__ == "__main__":
    main()
