#!/usr/bin/env python3
"""The torn start on supply meshes that drop (plan step 3): the bench's mesh
(`compare.py`, `op_mesh_1k`) with a load from supply to ground at every tap,
or stiffer rails, run through the core and through stock ngspice 45.2.

Usage: python3 -I drops.py <driver> [<plan field>=<value>...]

Per circuit: the worst rail drop, ngspice's iterations and the core's, the
rung each converged on, and the worst node difference over ngspice's own
acceptance bound (1 is the bound). The line: at most 5 core iterations on
the bench's own mesh, every answer inside the bound.
"""
import importlib.util
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("compare", os.path.join(HERE, "..", "vs-ngspice", "compare.py"))
compare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(compare)

# Input volts, rail ohms a segment, load ohms a tap (0: none): the check's table (r5/check section 4).
CASES = [(0.0, 0.5, 0), (0.55, 0.5, 0), (0.0, 0.5, 1e5), (0.0, 0.5, 3e4), (0.0, 0.5, 1e4), (0.0, 0.5, 5e3),
         (0.0, 0.5, 2e3), (0.0, 0.5, 1e3), (0.55, 0.5, 1e4), (0.55, 0.5, 2e3), (0.55, 100, 0), (0.55, 1000, 0)]


def mesh(volts, rail, load):
    d = compare.grid(24, 24, 4)
    d.sources = [(n, p, m, (k, volts if n == "vin" else v), a) for n, p, m, (k, v), a in d.sources]
    d.resistors = [(a, b, rail if ohms == 0.5 else ohms) for a, b, ohms in d.resistors]
    if load:
        d.resistors += [(f"pv{i}_{j}", f"pg{i}_{j}", load) for i in range(24) for j in range(24)]
    return d


def main():
    driver, pins = sys.argv[1], sys.argv[2:]
    compare.DRIVER["release"] = driver
    worst = 0
    with tempfile.TemporaryDirectory() as work:
        for index, case in enumerate(CASES):
            d = mesh(*case)
            ng = compare.run_ngspice(compare.NGSPICE, d.ngspice_deck("x").replace("rusage all", "rusage totiter"), work, f"c{index}")
            answers = compare.ngspice_answers(d, ng, None)
            iterations = re.search(r"Total iterations = (\d+)", ng["log"])
            core = compare.run_core("release", d.core_text(), work, f"c{index}", 1, pins=pins)
            against = compare.compare(d, answers, core)
            drop = max(compare.SUPPLY - v for n, v in answers.items() if n.startswith("v(pv"))
            stepped = " (gmin)" if "gmin" in ng["log"].lower() else ""
            print(f"input {case[0]} V, rails {case[1]} ohm, load {case[2]:g} ohm: drop {drop * 1e3:.3g} mV; "
                  f"ngspice {iterations.group(1) if iterations else '?'}{stepped}; core {core['iterations'][0]} [{core['continuation'][0]}] "
                  f"{core['run_ns'][0] / 1e6:.1f} ms; {against['max_over_acceptance']:.2g} of the bound", flush=True)
            worst = max(worst, against["max_over_acceptance"])
    raise SystemExit(0 if worst <= 1 else 1)


if __name__ == "__main__":
    main()
