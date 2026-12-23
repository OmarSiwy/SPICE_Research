#!/usr/bin/env python3
"""Stock ngspice 45.2 (one thread) on a layout's deck, from the same start: with KLU, or with --sparse its default, Sparse 1.3.

    python3 -I stock.py <name> [--fine | --finer] [--end <s>] [--no-write] [--sparse]

Writes cases/<name>.ngspice (every node, the start first) or, with --fine, cases/<name>.fine (steps of 1 ps, tolerances a
tenth), or, with --finer, cases/<name>.finer (0.5 ps, tolerances a hundredth: the fine run's own error). Prints ngspice's own counts and seconds as one line of JSON.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TESTBED = os.path.join(HERE, "..", "..", "testbed")
sys.dont_write_bytecode = True
sys.path[:0] = [HERE, TESTBED, os.path.join(TESTBED, "..", "vs-ngspice")]
import cases  # noqa: E402
import compare  # noqa: E402
import settle  # noqa: E402

DATA = settle.DATA
FINER = "--finer" in sys.argv


def start_of(name):
    with open(os.path.join(DATA, "cases", name + ".ngspice"), "rb") as file:
        _, columns = np.fromfile(file, np.int64, 2)
        return np.fromfile(file, np.float64, columns + 1)


def deck(name, start, end, fine, out, nodes):
    text, geometry, counts = ["* " + name], {}, {"r": 0, "c": 0, "m": 0}
    text += [compare.card(k)[0] for k in ("nch", "pch")]
    for line in open(os.path.join(DATA, "cases", name + ".txt")):
        w = line.split()
        if w[0] == "node":
            nodes.append(w[1])
        elif w[0] == "card":
            geometry[w[1]] = w[1].split("_")[0] + " " + " ".join(w[5:w.index("parameters")])
        elif w[0] == "vdc":
            text.append(f"v{w[1]} {w[1]} 0 dc {w[3]}")
        elif w[0] == "vpulse":
            text.append(f"v{w[1]} {w[1]} 0 pulse({' '.join(w[3:])})")
        elif w[0] in "rc":
            text.append(f"{w[0]}{counts[w[0]]} {w[1]} {w[2]} {w[3]}")
            counts[w[0]] += 1
        elif w[0] == "m":
            text.append(f"m{counts['m']} {w[2]} {w[3]} {w[4]} {w[5]} {geometry[w[1]]}")
            counts["m"] += 1
        elif w[0] == "tran":
            step, stop = w[1], end or float(w[2])
    text += [f".ic v({n})={v!r}" for n, v in zip(nodes, start[1:].tolist())]
    text += [(".options acct" if "--sparse" in sys.argv else ".options klu") + (" reltol=1e-5 vntol=1e-8" if FINER else " reltol=1e-4 vntol=1e-7" if fine else ""), ".control", "set wr_singlescale", "option numdgt=17",
             f"tran {step} {stop!r}" + (" 0 5e-13" if FINER else " 0 1e-12" if fine else "") + " uic", "rusage all", f"wrdata {out} " + " ".join(f"v({n})" for n in nodes), "quit", ".endc", ".end"]
    return "\n".join(text) + "\n"


def main():
    name, fine = sys.argv[1], FINER or "--fine" in sys.argv
    end = float(sys.argv[sys.argv.index("--end") + 1]) if "--end" in sys.argv else None
    start, nodes = start_of(name), []
    with tempfile.TemporaryDirectory(dir=DATA) as work:
        out = os.path.join(work, "out")
        text = deck(name, start, end, fine, out, nodes)
        if "--no-write" in sys.argv:
            text, files = "\n".join(line for line in text.split("\n") if not line.startswith("wrdata")), []
        else:
            text, files = cases.in_parts(text, out, nodes)
        path = os.path.join(work, "deck.cir")
        open(path, "w").write(text)
        began = time.time()
        run = subprocess.run([compare.NGSPICE, "-b", path], capture_output=True, text=True, cwd=work, env={**os.environ, "OMP_NUM_THREADS": "1"})
        wall = time.time() - began
        log = run.stdout + run.stderr
        if files:
            rows = cases.read_parts(files)
            settle.table(os.path.join(DATA, "cases", name + (".finer" if FINER else ".fine" if fine else ".ngspice")), np.vstack([start[None, :], rows]))
    fields = {}
    for line in log.splitlines():
        match = re.match(r"^([A-Za-z][A-Za-z ,\-]+?)(?: \(seconds\))? = ([-+0-9.eE]+)\s*$", line.strip())
        if match:
            fields[match.group(1)] = float(match.group(2))
    keep = {k: v for k, v in fields.items() if re.search("iterations|timepoints|time|load|solve|factor|reorder", k, re.I)}
    print(json.dumps({"case": name, "fine": fine, "end": end, "solver": "Sparse 1.3" if "--sparse" in sys.argv else "KLU", "wall_s": round(wall, 2), **keep}), flush=True)
    if not keep:
        print(log[-1500:])


if __name__ == "__main__":
    main()
