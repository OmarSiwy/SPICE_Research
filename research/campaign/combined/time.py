#!/usr/bin/env python3
"""A program of the testbed against stock ngspice in one turn on one core, the sides interleaved.

    build/timed.sh python3 time.py <case>[,<case>] <idea> [name=value ...] [/ <idea> [name=value ...]] ...

NGSPICE_THREADS=2,4 adds ngspice's OpenMP build on so many threads (its evaluation alone is threaded).

ngspice 47 with KLU, one thread, one node saved: its own `Transient analysis time`. Ours: `loop_s` or `loop_ms`, the loop
from the first step to the last, every node of every point kept. Both leave out reading, set-up and the operating point. Medians of
REPEATS (5); the added error and the parts come from a run of their own.
"""
import glob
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

PROGRAM = os.environ.get("TESTBED_PROGRAM", os.path.join(cases.DATA, "build", "testbed"))
NGSPICE = "/home/claude/work/r4/oracle/ng/bin/ngspice"
OPENMP = "/home/claude/work/r4/oracle/ng-omp/bin/ngspice"
LAYOUTS = ("digital_pll", "caravel_clocking", "mgmt_protect", "digital_pll_use", "caravel_clocking_use")


def deck_of(case, out):
    """The deck with one node saved. A layout starts from its settled state, as its run here does (campaign matrix, stock.py)."""
    if case not in LAYOUTS:
        d = cases.describe(case)
        d.watch = d.nodes[:1]
        return d.ngspice_deck(out).replace(".control\n", f".save v({d.nodes[0]})\n.control\n")
    os.environ["MATRIX_DATA"] = cases.DATA
    sys.path.insert(0, os.path.join(HERE, "..", "matrix"))
    import stock
    nodes = []
    lines = stock.deck(case, stock.start_of(case), None, False, out, nodes).split("\n")
    return "\n".join(line for line in lines if not line.startswith("wrdata")).replace(".control\n", f".save v({nodes[0]})\n.control\n")


def pin(threads):
    """Real cores first: the processors that share a core with an earlier one come last."""
    cores, later = {}, []
    for cpu in range(os.cpu_count()):
        at = f"/sys/devices/system/cpu/cpu{cpu}/topology/thread_siblings_list"
        core = open(at).read().strip() if os.path.exists(at) else str(cpu)
        if core in cores.values():
            later.append(cpu)
        else:
            cores[cpu] = core
    return ["taskset", "-c", ",".join(str(k) for k in (list(cores) + later)[:threads])]


def ngspice(case, threads=1, openmp=None):
    """`openmp`: that build even for one thread; without it, for more than one."""
    openmp = threads > 1 if openmp is None else openmp
    with tempfile.TemporaryDirectory() as work:
        deck = deck_of(case, os.path.join(work, "out"))
        if openmp:
            deck = deck.replace(".control\n", f".control\nset num_threads={threads}\n")
        path = os.path.join(work, "x.cir")
        open(path, "w").write(deck)
        done = subprocess.run([*pin(threads), OPENMP if openmp else NGSPICE, "-b", path], capture_output=True, text=True, cwd=work, env={**os.environ, "OMP_NUM_THREADS": str(threads)})
    text = done.stdout + done.stderr
    part = lambda name: float(re.search(name + r" = ([0-9.e+-]+)", text)[1])
    return part("Transient analysis time"), int(part("Transient iterations"))


def ours(case, side, *extra):
    idea, *options = side.split()
    threads = next((int(o[8:]) for o in options if o.startswith("threads=")), 1)
    done = subprocess.run([*pin(threads), PROGRAM, "tran", case, f"ideas={idea}", f"data={cases.DATA}", *options, *extra], capture_output=True, text=True)
    if done.returncode == 3:
        raise ValueError(done.stderr.strip())
    if done.returncode:
        raise SystemExit(done.stderr[-2000:])
    r = json.loads(done.stdout)
    return r["notes"]["loop_s"] if "loop_s" in r["notes"] else r["notes"]["loop_ms"] / 1e3, r


def main():
    sides = [s.strip() for s in " ".join(sys.argv[2:]).split(" / ")]
    model = next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name"))
    cores = len({open(p).read() for p in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/topology/thread_siblings_list")})
    print(f"{model}; {os.cpu_count()} processors on {cores} cores; load {os.getloadavg()[0]:.2f}", flush=True)
    for case in sys.argv[1].split(","):
        stock, mine = [], {}
        teams = {int(t): [] for t in os.environ.get("NGSPICE_THREADS", "").split(",") if t}
        for s in sides:                         # one run first: a program may refuse a case, and its waveform is looked at before its time
            try:
                cases.beside_ngspice(case, lambda word: ours(case, s, word))
                mine[s] = []
            except ValueError as why:
                print(f"{case}: {s} {why}")
        for _ in range(int(os.environ.get("REPEATS", "5"))):
            stock.append(ngspice(case)[0])
            for t in teams:
                teams[t].append(ngspice(case, t)[0])
            for s in mine:
                mine[s].append(ours(case, s)[0])
        middle = statistics.median(stock)
        print(f"{case}\n  {'ngspice KLU':44s} {middle * 1e3:9.1f} ms ({min(stock) * 1e3:.1f} to {max(stock) * 1e3:.1f})")
        for t, v in teams.items():
            print(f"  {'ngspice KLU, OpenMP, ' + str(t) + ' threads':44s} {statistics.median(v) * 1e3:9.1f} ms ({min(v) * 1e3:.1f} to {max(v) * 1e3:.1f})  {middle / statistics.median(v):.1f}x")
        for s in mine:
            print(f"  {s:44s} {statistics.median(mine[s]) * 1e3:9.1f} ms ({min(mine[s]) * 1e3:.1f} to {max(mine[s]) * 1e3:.1f})  {middle / statistics.median(mine[s]):.1f}x")
            r = ours(case, s, "profile=1", "added=1")[1]
            print("    parts: " + ", ".join(f"{k} {v:.4g}" for k, v in r["notes"].items() if k.endswith(("_s", "_ms", "_us")) or k.startswith("exact") or k == "held") + "\n    " + ", ".join(f"{k} {r['counts'][k]}" for k in ("steps", "rejected", "iterations", "evaluations", "factors", "solves")) + f"; added error {r.get('added')}", flush=True)


if __name__ == "__main__":
    main()
