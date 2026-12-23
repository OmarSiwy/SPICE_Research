#!/usr/bin/env python3
"""cp-explicit against ngspice at equal error: python3 ../campaign/paths/explicit_error.py <case> ...   in research/testbed"""
import json
import os
import subprocess
import sys

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
BUILD = os.environ.get("BUILD", f"{DATA}/build")


def run(case, *options):
    done = subprocess.run([f"{BUILD}/testbed", "tran", case, f"data={DATA}", *options], capture_output=True, text=True)
    return json.loads(done.stdout) if done.returncode == 0 else done.stderr.strip()[-120:]


errors = lambda d: {k: (v["worst"], v["rms"]) for k, v in d.items() if isinstance(v, dict) and "worst" in v and "rms" in v}
for case in sys.argv[1:]:
    base = run(case)
    limit = errors(base)
    print(f"{case}: ngspice {base['counts']['steps']} steps, {base['counts']['iterations']} iterations; errors " + ", ".join(f"{k} {a:.4g} {b:.4g}" for k, (a, b) in limit.items()), flush=True)
    for tol in ("3e-2", "1e-2", "3e-3", "1e-3", "3e-4", "1e-4"):
        for more in ((), ("sweeps=4",)) if tol == "1e-3" else ((),):
            d = run(case, "ideas=cp-explicit", f"tol={tol}", *more)
            if isinstance(d, str):
                print(f"   tol {tol} {' '.join(more)}: {d}", flush=True)
                continue
            n = d["notes"]
            print(f"   tol {tol} {' '.join(more):9}: {d['counts']['steps']:5} steps, {d['counts']['rejected']:4} refused, {int(n['in_a_row']):5} evaluations in a row, {int(n['in_a_row'] - n['reusable']):5} with the last one used again; over ngspice's: "
                  + ", ".join(f"{k} {a / limit[k][0]:.2f} {b / limit[k][1]:.2f}" for k, (a, b) in errors(d).items() if k in limit), flush=True)
