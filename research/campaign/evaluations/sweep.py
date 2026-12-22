#!/usr/bin/env python3
"""Error over ngspice's own, case by case, at default tolerances: sweep.py <case,...> <idea,...> [name=value ...]
The class of an idea is `no worse` only if no ratio here is above 1. TESTBED_DATA as in own.py."""
import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

DATA = os.environ["TESTBED_DATA"]


def run(case, ideas, options):
    done = subprocess.run([f"{DATA}/build/testbed", "tran", case, f"ideas={ideas}", f"data={DATA}"] + options, capture_output=True, text=True)
    return json.loads(done.stdout) if done.returncode == 0 else {"refused": done.stderr.strip()}


def main():
    ideas, options = sys.argv[2], sys.argv[3:]
    names = sys.argv[1].split(",")
    top = [0, 0]
    with ThreadPoolExecutor(2) as pool:
        for name, base, mine in zip(names, pool.map(lambda c: run(c, "", []), names), pool.map(lambda c: run(c, ideas, options), names)):
            if "refused" in mine:
                print(name, mine["refused"])
                continue
            ratio = [mine["error"][n] / base["error"][n] - 1 for n in ("worst", "rms")]
            top = [max(a, b) for a, b in zip(top, ratio)]
            b, m = base["counts"], mine["counts"]
            audit = {k[6:]: float(f"{v:.3g}") for k, v in mine["notes"].items() if k.startswith("audit")}
            print(f"  {name:20s} worst {ratio[0]:+.1e} rms {ratio[1]:+.1e} | evaluations {b['evaluations']} to {m['evaluations']} ({b['evaluations'] / max(1, m['evaluations']):.2f}x) systems {b['iterations']} to {m['iterations']}, steps {b['steps']} to {m['steps']} {audit or ''}", flush=True)
    print(f"{ideas} {' '.join(options)}: highest worst {top[0]:+.1e}, rms {top[1]:+.1e}")


if __name__ == "__main__":
    main()
