#!/usr/bin/env python3
"""A program of the testbed against stock ngspice in one turn on one core, the sides interleaved.

    build/timed.sh python3 time.py <case>[,<case>] <idea> [name=value ...] [/ <idea> [name=value ...]] ...

ngspice 45.2 with KLU, one thread, one node saved: its own `Transient analysis time`. Ours: `loop_s` or `loop_ms`, the loop
from the first step to the last, every node of every point kept. Both leave out reading, set-up and the operating point. Medians of
REPEATS (5); the added error and the parts come from a run of their own.
"""
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import cases  # noqa: E402

PROGRAM = os.path.join(cases.DATA, "build", "testbed")
NGSPICE = "/home/claude/work/r4/oracle/ng/bin/ngspice"
PIN = ["taskset", "-c", "0"]


def ngspice(case):
    d = cases.describe(case)
    d.watch = d.nodes[:1]
    with tempfile.TemporaryDirectory() as work:
        deck = d.ngspice_deck(os.path.join(work, "out")).replace(".control\n", f".save v({d.nodes[0]})\n.control\n")
        path = os.path.join(work, "x.cir")
        open(path, "w").write(deck)
        done = subprocess.run([*PIN, NGSPICE, "-b", path], capture_output=True, text=True, cwd=work, env={**os.environ, "OMP_NUM_THREADS": "1"})
    text = done.stdout + done.stderr
    part = lambda name: float(re.search(name + r" = ([0-9.e+-]+)", text)[1])
    return part("Transient analysis time"), int(part("Transient iterations"))


def ours(case, side, *extra):
    idea, *options = side.split()
    done = subprocess.run([*PIN, PROGRAM, "tran", case, f"ideas={idea}", f"data={cases.DATA}", *options, *extra], capture_output=True, text=True)
    if done.returncode == 3:
        raise ValueError(done.stderr.strip())
    if done.returncode:
        raise SystemExit(done.stderr[-2000:])
    r = json.loads(done.stdout)
    return r["notes"]["loop_s"] if "loop_s" in r["notes"] else r["notes"]["loop_ms"] / 1e3, r


def main():
    sides = [s.strip() for s in " ".join(sys.argv[2:]).split(" / ")]
    model = next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name"))
    print(f"{model}; load {os.getloadavg()[0]:.2f}", flush=True)
    for case in sys.argv[1].split(","):
        stock, mine = [], {}
        for s in sides:                         # one run first: a program may refuse a case
            try:
                ours(case, s)
                mine[s] = []
            except ValueError as why:
                print(f"{case}: {s} {why}")
        for _ in range(int(os.environ.get("REPEATS", "5"))):
            stock.append(ngspice(case)[0])
            for s in mine:
                mine[s].append(ours(case, s)[0])
        middle = statistics.median(stock)
        print(f"{case}\n  {'ngspice KLU':44s} {middle * 1e3:9.1f} ms ({min(stock) * 1e3:.1f} to {max(stock) * 1e3:.1f})")
        for s in mine:
            print(f"  {s:44s} {statistics.median(mine[s]) * 1e3:9.1f} ms ({min(mine[s]) * 1e3:.1f} to {max(mine[s]) * 1e3:.1f})  {middle / statistics.median(mine[s]):.1f}x")
            r = ours(case, s, "profile=2", "added=1")[1]
            print("    parts: " + ", ".join(f"{k} {v:.4g}" for k, v in r["notes"].items() if k.endswith(("_s", "_ms"))) + "\n    " + ", ".join(f"{k} {r['counts'][k]}" for k in ("steps", "rejected", "iterations", "evaluations", "factors", "solves")) + f"; added error {r.get('added')}", flush=True)


if __name__ == "__main__":
    main()
