#!/usr/bin/env python3
"""Two builds or settings of the core at the same moved tolerances: the runs that research/campaign/matrix/paired.py judges.

    python3 moved.py <name>=<vs-driver>[,<setting>...] <name>=... ngspice=<ngspice> [pairs=60] [jobs=12] -- <deck>...  > runs.jsonl
    python3 ../campaign/matrix/paired.py <name> <name> runs.jsonl

`reltol`, `vntol`, `abstol` and `chgtol` move together from 0.999 to 1.001 of their defaults, one worker a run. Errors are at the
run's own points against the fine table; `ngspice_error` is that ngspice's at its defaults, the unit paired.py counts in.
"""
import concurrent.futures
import json
import os
import subprocess
import sys
import tempfile

import numpy as np

import fastest

DEFAULTS = {"reltol": 1e-3, "vntol": 1e-6, "abstol": 1e-12, "chgtol": 1e-14}


def core(circuit, deck, work, side, scale):
    name, (program, *settings) = side
    answers = os.path.join(work, f"{name}-{scale:.8f}")
    moved = [f"accuracy.{k}={v * scale:.12g}" for k, v in DEFAULTS.items()]
    subprocess.run([program, deck, answers, "workers=1", "repeats=1", *moved, *settings], check=True, capture_output=True)
    out = fastest.c.parse_core(open(answers).read())
    os.remove(answers)
    if out["status"] != "complete":
        raise SystemExit(f"{name} on {circuit.name} at {scale}: {out['status']}")
    return {"case": circuit.name, "idea": f"core {name} scale={scale:.8f}", "error": fastest.errors(circuit, out["rows"]), "steps": out["steps"]["accepted"], "rejected": out["steps"]["rejected"], "iterations": sum(out["iterations"])}


def main():
    cut = sys.argv.index("--")
    given = dict(w.split("=", 1) for w in sys.argv[1:cut])
    pairs, jobs, ngspice = int(given.pop("pairs", 60)), int(given.pop("jobs", 12)), given.pop("ngspice")
    sides = [(name, text.split(",")) for name, text in given.items()]
    for name in sys.argv[cut + 1:]:
        circuit = fastest.Layout(name) if name in fastest.LAYOUTS or name[1] == "_" else fastest.Circuit(name)    # `w_ring_0v9`: known by its files alone
        with tempfile.TemporaryDirectory(dir="/dev/shm") as work, concurrent.futures.ThreadPoolExecutor(jobs) as pool:
            deck = os.path.join(work, "core.txt")
            open(deck, "w").write(circuit.core)
            open(os.path.join(work, "x.cir"), "w").write(fastest.deck_of(circuit, os.path.join(work, "out"), "KLU", 0))
            subprocess.run([ngspice, "-b", "x.cir"], cwd=work, check=True, capture_output=True)
            own = fastest.errors(circuit, np.loadtxt(os.path.join(work, "out"), skiprows=1, ndmin=2))
            print(json.dumps({"case": name, "idea": "exact", "ngspice_error": own}))
            scales = [.999 + .002 * k / (pairs - 1) for k in range(pairs)]
            for row in pool.map(lambda job: core(circuit, deck, work, *job), [(side, s) for s in scales for side in sides]):
                print(json.dumps(row), flush=True)


if __name__ == "__main__":
    main()
