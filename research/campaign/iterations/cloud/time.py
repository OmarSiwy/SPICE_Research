#!/usr/bin/env python3
"""The relaxation against ngspice on one machine, interleaved. `time.py <case> <threads,...> [name=value ...]`
VARIANTS="ci-relax-timed / ci-relax-packed batch=8 / ..." times several programs in the same turn (default: ci-relax-timed).

ngspice: stock 47 on one thread with its two solvers (Sparse 1.3, its default, and KLU), and its OpenMP build on the most
threads asked. Its time is its own `Transient analysis time`; ours the loop from the first step to the last. Both leave out
reading, set-up and the operating point. Writing the results is off for ngspice (one node is saved) and in for us."""
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import own  # noqa: E402
import cases  # noqa: E402

case, threads, options = sys.argv[1], [int(t) for t in sys.argv[2].split(",")], sys.argv[3:]
repeats = int(os.environ.get("REPEATS", "3"))
own.need([case])
PROGRAM = os.environ.get("PROGRAM", os.path.join(cases.DATA, "build", "testbed"))
VARIANTS = [v.split() for v in os.environ.get("VARIANTS", "ci-relax-timed").split("/")]
ORACLE = "/home/claude/work/r4/oracle"


def ngspice(folder, solver, cores):
    d = cases.describe(case)
    d.watch = d.nodes[:1]
    with tempfile.TemporaryDirectory() as work:
        deck = d.ngspice_deck(os.path.join(work, "out"))
        if solver == "sparse":
            deck = deck.replace(".options klu\n", "")
        deck = deck.replace("rusage all", "rusage all").replace(".control\n", ".save v(" + d.nodes[0] + ")\n.control\n" + (f"set num_threads={cores}\n" if cores > 1 else ""))
        path = os.path.join(work, "x.cir")
        open(path, "w").write(deck)
        done = subprocess.run([f"{ORACLE}/{folder}/bin/ngspice", "-b", path], capture_output=True, text=True, cwd=work, env={**os.environ, "OMP_NUM_THREADS": str(cores)})
        text = done.stdout + done.stderr
        found = re.search(r"Transient analysis time = ([0-9.e+-]+)", text)
        if not found:
            raise SystemExit(text[-3000:])
        return float(found[1]), int(re.search(r"Transient iterations = (\d+)", text)[1])


def ours(variant, cores, extra=()):
    done = subprocess.run([PROGRAM, "tran", case, f"ideas={variant[0]}", *variant[1:], f"data={cases.DATA}", f"threads={cores}", *options, *extra], capture_output=True, text=True)
    if done.returncode:
        raise SystemExit(done.stderr[-2000:])
    return json.loads(done.stdout)


sides = {"ngspice KLU, 1": lambda: ngspice("ng", "klu", 1)[0], **({} if os.environ.get("NO_SPARSE") else {"ngspice Sparse, 1": lambda: ngspice("ng", "sparse", 1)[0]})}
if max(threads) > 1:
    sides[f"ngspice OpenMP KLU, {max(threads)}"] = lambda: ngspice("ng-omp", "klu", max(threads))[0]
for v in VARIANTS:
    for t in threads:
        sides[f"{' '.join(v)}, {t}"] = lambda v=v, t=t: ours(v, t)["notes"]["loop_ms"] / 1e3
for v in VARIANTS:
    cases.beside_ngspice(case, lambda word: ours(v, 1, (word,)))
seconds = {k: [] for k in sides}
for _ in range(repeats):
    for name, run in sides.items():
        seconds[name].append(run())
best = min(statistics.median(v) for k, v in seconds.items() if k.endswith(", 1") and k.startswith("ngspice"))
print(f"{case} {' '.join(options)}: seconds of the transient, median of {repeats} (least, most); against the faster ngspice on one thread")
for name, v in seconds.items():
    print(f"  {name:34s} {statistics.median(v):9.4f}  ({min(v):.4f}, {max(v):.4f})  {best / statistics.median(v):7.1f}x")
for v in VARIANTS:
    r = ours(v, 1, ("profile=1", "added=1"))
    print(f"  {' '.join(v)}, profile on one thread: " + ", ".join(f"{k} {n:.4g}" for k, n in r["notes"].items()), "| evaluations", r["counts"]["evaluations"], "| added error", r.get("added"), "| total", r["error"])
    print("  bits: " + " ".join(ours(v, t)["answer"] for t in threads))
