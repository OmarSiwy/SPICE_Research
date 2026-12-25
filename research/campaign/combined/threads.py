#!/usr/bin/env python3
"""a-timed on one thread and on more, each on a real core of its own, and what the same program says of more cores than are here.

    python3 threads.py <case>[,<case>] [--threads 1,2] [--before <program>] [--factor held|auto] [--parts 2,4,8,16,32] [--stock] [--same 1,2] [--with order=amd,...]

--parts: u2 is this circuit's own number of parts on two cores.
--with: options of this build alone, not of the one before.
--same: the same number of cores for both: ngspice's plain build on one thread and its OpenMP build on each of these, all in
the same turn, and at each number the faster of what ngspice has (its plain build too) over a-timed.
Runs are interleaved, REPEATS (5) of each; medians, with least and most. `before`: another build, on the same threads.
The bits are compared at every number of threads. Then, for each of --parts, one thread's trace
(engine/team.hpp): the longest part between two meetings and what one thread does alone, added up over the run, are what so
many cores would take, but for the meetings themselves and for memory that has to cross between cores.
"""
import argparse
import importlib.util
import json
import os
import statistics
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("turns", os.path.join(HERE, "time.py"))
turns = importlib.util.module_from_spec(spec)
spec.loader.exec_module(turns)
PHASES = ("test", "evaluate", "assemble", "held", "publish", "bound", "step")


def run(program, case, threads, *options):
    done = subprocess.run([*turns.pin(threads), program, "tran", case, "ideas=a-timed", f"data={turns.cases.DATA}", f"threads={threads}", *options], capture_output=True, text=True)
    if done.returncode:
        raise SystemExit(f"{case} {options}: {done.stderr[-1000:]}")
    return json.loads(done.stdout)


def main():
    parser = argparse.ArgumentParser(usage=__doc__)
    parser.add_argument("cases")
    parser.add_argument("--threads", default="1,2")
    parser.add_argument("--before")
    parser.add_argument("--factor", default="held")
    parser.add_argument("--parts", default="2,4,8,16,32")
    parser.add_argument("--stock", action="store_true")
    parser.add_argument("--same", default="")
    parser.add_argument("--with", dest="more", default="")
    a = parser.parse_args()
    same = [int(t) for t in a.same.split(",") if t]
    more = [o for o in a.more.split(",") if o]
    a.stock = a.stock or bool(same)
    table = []
    teams = [int(t) for t in a.threads.split(",")]
    model = next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name"))
    siblings = [open(f"/sys/devices/system/cpu/cpu{k}/topology/thread_siblings_list").read().strip() for k in range(os.cpu_count())]
    print(f"{model}; {os.cpu_count()} processors on {len(set(siblings))} cores; load {os.getloadavg()[0]:.2f}; factor={a.factor} {a.more}", flush=True)
    for case in a.cases.split(","):
        took, answers = {}, {}
        if a.stock:
            turns.cases.beside_ngspice(case, lambda word: run(turns.PROGRAM, case, 1, f"factor={a.factor}", *more, word))
        for _ in range(int(os.environ.get("REPEATS", "5"))):
            if a.stock:
                took.setdefault("ngspice KLU", []).append(turns.ngspice(case)[0])
            for t in same:
                took.setdefault(f"ngspice OpenMP {t}", []).append(turns.ngspice(case, t, openmp=True)[0])
            if a.before:
                for t in teams:
                    took.setdefault(f"before, {t} thread{'s' * (t > 1)}", []).append(run(a.before, case, t, f"factor={a.factor}")["notes"]["loop_s"])
            for t in teams:
                r = run(turns.PROGRAM, case, t, f"factor={a.factor}", *more)
                took.setdefault(f"{t} thread{'s' * (t > 1)}", []).append(r["notes"]["loop_s"])
                answers.setdefault(r["answer"], []).append(t)
        one = statistics.median(took["1 thread"])
        print(f"{case}; {r['notes'].get('parts', 0):.0f} parts; bits at {a.threads} threads: " + ("equal" if len(answers) == 1 else f"{len(answers)} different answers"))
        for name, v in took.items():
            m = statistics.median(v)
            stock = f"  ngspice over it {statistics.median(took['ngspice KLU']) / m:.1f}" if a.stock else ""
            print(f"  {name:18s} {m * 1e3:9.1f} ms ({min(v) * 1e3:.1f} to {max(v) * 1e3:.1f}){' SPREAD' if max(v) > 1.2 * min(v) else ''}  1 thread over it {one / m:.2f}{stock}")
        for t in same:
            both = {"KLU": statistics.median(took["ngspice KLU"]), "OpenMP": statistics.median(took[f"ngspice OpenMP {t}"])}
            best, mine = min(both, key=both.get), took[f"{t} thread{'s' * (t > 1)}"]
            ends = took["ngspice KLU" if best == "KLU" else f"ngspice OpenMP {t}"]
            table.append((case, t, both["KLU"], both["OpenMP"], statistics.median(mine), both[best] / statistics.median(mine), min(ends) / max(mine), max(ends) / min(mine)))
        if not a.parts:
            continue
        parts = {}
        for t in teams:
            if a.before:
                parts["before", t] = run(a.before, case, t, f"factor={a.factor}", "profile=1")["notes"]
            parts["", t] = run(turns.PROGRAM, case, t, f"factor={a.factor}", "profile=1", *more)["notes"]
        names = ("test", "evaluate", "assemble", "held", "held_factor", "exact", "publish", "bound", "loop")
        print("    ms by part       " + "".join(f"{x:>12s}" for x in names))
        for (which, t), n in parts.items():
            print(f"    {which + ' ' * bool(which) + str(t) + ' threads':16s} " + "".join(f"{n[x + '_s'] * 1e3:12.1f}" for x in names))
        print("    trace of 1 thread, ms: all the parts / the longest + one alone, meetings")
        for program, p in [(program, p) for p in a.parts.split(",") for program in ([a.before] if a.before else []) + [turns.PROGRAM]]:
            r = run(program, case, 1, f"factor={a.factor}", *([f"parts={p}", "trace=1"] if p[0] != "u" else [f"trace={p[1:]}"]), *(more if program == turns.PROGRAM else []))
            n = r["notes"]
            row = {x: [n[f"trace_{x}_{k}"] for k in ("parts", "path", "alone", "meetings")] for x in PHASES}
            whole = [sum(v[k] for v in row.values()) for k in range(4)]
            if "trace_test_path" not in n:
                continue
            print(f"    {'before ' * (program == a.before)}{p:>3s} parts, top {n['top_rows']:.0f}: " + "  ".join(f"{x} {v[0]:.1f}/{v[1]:.1f}+{v[2]:.1f} {v[3]:.0f}" for x, v in row.items())
                  + f" | all {whole[0] + whole[2]:.1f} -> {whole[1] + whole[2]:.1f} ms, {whole[3]:.0f} meetings; {r['counts']['iterations']} iterations, {r['counts']['solves']} directions, {r['counts']['evaluations']} evaluations", flush=True)
    if table:
        print("the same cores for both, ms; the faster ngspice over a-timed, and the least and most that single runs give\n  case               cores   plain KLU   OpenMP KLU    a-timed    ratio")
        for case, t, klu, openmp, mine, ratio, low, high in table:
            print(f"  {case:18s} {t:5d} {klu * 1e3:11.0f} {openmp * 1e3:12.0f} {mine * 1e3:10.1f} {ratio:8.1f} ({low:.1f} to {high:.1f})")


if __name__ == "__main__":
    main()
