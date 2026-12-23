#!/usr/bin/env python3
"""The layouts as transient cases on a machine that has only this repository: the deck from the public chip files (the
matrix batch's designs.py, c-matrix), the start from start_<name>.npz, which that batch settled. No fine run: `added error`
is then held to ngspice's own distance alone, the stricter half of the rule.

    python3 ../campaign/card/layout_case.py digital_pll caravel_clocking     in research/testbed
"""
import os, subprocess, sys
import numpy as np
here = os.path.dirname(os.path.abspath(__file__)); testbed = os.path.join(here, "..", "..", "testbed")
data = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data"); os.environ["MATRIX_DATA"] = data
sys.dont_write_bytecode = True
sys.path[:0] = [here, testbed]
import layouts  # noqa: E402
import designs  # noqa: E402
for name in sys.argv[1:]:
    if not os.path.exists(os.path.join(layouts.DESIGNS, f"ckt_{name}.pkl")):
        subprocess.run([sys.executable, "-I", os.path.join(testbed, "sky130.py"), layouts.DESIGNS, name], check=True)
    for folder in ("designs", "cases"): os.makedirs(os.path.join(data, folder), exist_ok=True)
    designs.write(name)
    x = np.load(os.path.join(here, f"start_{name}.npz"))["x"]
    with open(os.path.join(data, "cases", name + ".ngspice"), "wb") as out:
        np.array([1, x.size], np.int64).tofile(out); np.concatenate([[0.0], x]).tofile(out)
