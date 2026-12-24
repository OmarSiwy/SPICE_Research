#!/usr/bin/env python3
"""Verdict 5 of README.md: TR-BDF2 against the trapezoid at equal error.

    python3 digital.py run <out.jsonl> [name ...]      environment as arms.py's
    python3 digital.py judge <out.jsonl> [without=<name>,...]
"""
import collections
import json
import math
import multiprocessing
import os
import re
import statistics as st
import subprocess
import sys
import tempfile

LEVELS = (8, 4, 2, 1, .5, .25, .125)
ARMS = {"S": (), "T": ("integrator=trapezoid_gear2",)}


def digital(core, level):
    """The deck with an idle divider and its longest step at ngspice's own times the root of `level`."""
    tran = re.search(r"^tran .*$", core, re.M)[0]
    word, step, end, *own = tran.split()
    longest = float(own[0]) if own else min(float(step), float(end) / 50)
    first = re.search(r"^(?!node)\S+ .*$", core, re.M)[0]
    core = core.replace(first, "node idle_c\nnode idle_o\n" + first, 1)
    return core.replace(tran, f"vdc idle_c 0 0.0\ntoggle idle_c idle_o\n{word} {step} {end} {longest * math.sqrt(level)!r}", 1)


def one(job):
    import arms as run
    name, arm, level, nudge = job
    c, row = run.circuit_of(name), {"circuit": name, "arm": arm, "level": level, "nudge": nudge}
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        deck, answers = os.path.join(work, "deck"), os.path.join(work, "answers")
        open(deck, "w").write(digital(c.core, level))
        moved = [f"accuracy.{k}={v * level * nudge:.12g}" for k, v in run.DEFAULTS.items()]
        try:
            done = subprocess.run([run.DRIVER, deck, answers, "workers=1", "repeats=1", *moved, *ARMS[arm]], capture_output=True, text=True, timeout=run.LIMIT)
        except subprocess.TimeoutExpired:
            return {**row, "refused": f"over {run.LIMIT} s"}
        if done.returncode or not os.path.exists(answers):
            return {**row, "refused": (done.stderr or str(done.returncode)).split("\n")[0][:120]}
        text = open(answers).read()
        out = run.compare.parse_core(text)
        if out["status"] != "complete":
            return {**row, "refused": out["status"]}
        row["worst"], row["rms"] = c.errors(out["rows"])
        row["plan"] = re.search(r"^integrator\s+(\S+)", text, re.M)[1]
        row["counts"] = [out["steps"]["accepted"], out["steps"]["rejected"], out["steps"]["iterations"]]
    return row


def at_error(curve, error):
    """Iterations of a curve of (rms, iterations) at `error`, and whether it had to be the nearest end."""
    curve = sorted(curve)
    if error <= curve[0][0] or error >= curve[-1][0]:
        return (curve[0] if error <= curve[0][0] else curve[-1])[1], True
    for (e0, n0), (e1, n1) in zip(curve, curve[1:]):
        if e0 <= error <= e1:
            u = math.log(error / e0) / math.log(e1 / e0) if e1 > e0 else 0
            return n0 * (n1 / n0) ** u, False


def judge():
    import csv
    here = os.path.dirname(os.path.abspath(__file__))
    out = next((w[8:].split(",") for w in sys.argv if w.startswith("without=")), [])
    table = {r["circuit"]: r for r in csv.DictReader(open(os.path.join(here, "circuits.tsv")), delimiter="\t")}
    runs, refused = collections.defaultdict(list), collections.Counter()
    for line in open(sys.argv[2]):
        r = json.loads(line)
        if "refused" in r:
            refused[r["circuit"], r["arm"], r["refused"]] += 1
        else:
            runs[r["circuit"], r["arm"], r["level"]].append(r)
    mean = lambda name, arm, level, f: st.mean(f(r) for r in runs[name, arm, level])
    found, floor = {}, []
    for name in table:
        if name in out or not (runs[name, "S", 1] and runs[name, "T", 1]):
            continue
        s, t = (mean(name, a, 1, lambda r: r["rms"]) for a in "ST")
        if max(s, t) < 10e-6:
            floor.append(name); continue
        its, itt = (mean(name, a, 1, lambda r: r["counts"][2]) for a in "ST")
        curve = [(mean(name, "T", l, lambda r: r["rms"]), mean(name, "T", l, lambda r: r["counts"][2])) for l in LEVELS if runs[name, "T", l]]
        need, end = at_error(curve, s)
        steps = [mean(name, a, 1, lambda r: r["counts"][0] + r["counts"][1]) for a in "ST"]
        found[name] = (its / need, end, s / t, its / itt, steps[0] / steps[1], 1e3 * t)
    families = collections.defaultdict(list)
    for name in found:
        families[table[name]["kind"], table[name]["family"]].append(name)
    geometric = lambda v: math.exp(st.mean(map(math.log, v)))
    for i, what in ((0, "work at equal error"), (2, "rms error at level 1"), (3, "iterations at level 1"), (4, "steps tried at level 1")):
        of = {f: geometric([found[n][i] for n in names]) for f, names in families.items()}
        print(f"{what:24} {geometric(of.values()):.3f} over {len(of)} families;", " ".join(f"{k} {geometric([v for (kind, _), v in of.items() if kind == k]):.2f}" for k in dict.fromkeys(k for k, _ in of)))
    print("over 1.10 of the error for more iterations:", " ".join(n for n, f in found.items() if f[2] > 1.10 and f[3] > 1) or "none")
    print("under the floor:", " ".join(floor) or "none")
    for name, f in sorted(found.items(), key=lambda x: -x[1][0]):
        print(f"  {name:22} {table[name]['kind']:9} work {f[0]:.3f}{' (end)' if f[1] else '      '} error {f[2]:.3f} of {f[5]:.4f} mV, iterations {f[3]:.3f}, steps {f[4]:.3f}")
    print("refused:", dict(refused))


def main():
    if sys.argv[1] == "judge":
        return judge()
    import arms as run
    names = sys.argv[3:] or [r["circuit"] for r in run.TABLE]
    had = {json.loads(line)["circuit"] for line in open(sys.argv[2])} if os.path.exists(sys.argv[2]) else set()
    with multiprocessing.Pool(run.JOBS) as pool:
        for name in names:
            if name in had:
                continue
            rows = pool.map(one, [(name, a, level, nudge) for level in LEVELS for nudge in (.999, 1., 1.001) for a in ARMS], 1)
            with open(sys.argv[2], "a") as file:
                file.write("".join(json.dumps(r) + "\n" for r in rows))
            print(name, flush=True)


if __name__ == "__main__":
    main()
