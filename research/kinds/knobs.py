#!/usr/bin/env python3
"""Verdict 6 of README.md: what each knob for more care gives and costs, by kind of circuit.

    python3 knobs.py run <out.jsonl> [name ...]     environment as arms.py's
    python3 knobs.py judge <out.jsonl> <runs.jsonl with arms.py's care>
"""
import collections
import csv
import json
import math
import os
import statistics as st
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
# Accuracy options, and the longest step over ngspice's own.
KNOBS = {"default": ({}, 1), "trtol 3.5": ({"trtol": 3.5}, 1), "trtol 1": ({"trtol": 1.}, 1), "reltol 1e-4": ({"reltol": 1e-4}, 1),
         "step 1/2": ({}, .5), "step 1/4": ({}, .25)}
NUDGES = (.999, .9995, 1., 1.0005, 1.001)
FLOOR, BLIND = 10e-6, .9


def one(job):
    import re
    import subprocess
    import tempfile

    import arms
    name, knob, nudge = job
    options, longest = KNOBS[knob]
    c, row = arms.circuit_of(name), {"circuit": name, "knob": knob, "nudge": nudge}
    core = c.core
    if longest != 1:
        tran = re.search(r"^tran .*$", core, re.M)[0]
        word, step, end, *own = tran.split()
        most = float(own[0]) if own else min(float(step), float(end) / 50)
        core = core.replace(tran, f"{word} {step} {end} {longest * most!r}", 1)
    values = {**arms.DEFAULTS, "trtol": 7., **options}
    moved = [f"accuracy.{k}={v * (1 if k == 'trtol' else nudge):.12g}" for k, v in values.items()]
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        deck, answers = os.path.join(work, "deck"), os.path.join(work, "answers")
        open(deck, "w").write(core)
        done = subprocess.run([arms.DRIVER, deck, answers, "workers=1", "repeats=1", *moved], capture_output=True, text=True, timeout=arms.LIMIT)
        if done.returncode or not os.path.exists(answers):
            return {**row, "refused": (done.stderr or str(done.returncode)).split("\n")[0][:120]}
        out = arms.compare.parse_core(open(answers).read())
        if out["status"] != "complete":
            return {**row, "refused": out["status"]}
        row["worst"], row["rms"] = c.errors(out["rows"])
        row["steps"], row["rejected"], row["iterations"] = (out["steps"][k] for k in ("accepted", "rejected", "iterations"))
    return row


def run():
    import multiprocessing

    import arms
    names = sys.argv[3:] or [r["circuit"] for r in arms.TABLE if r["kind"] != "meyer"]
    had = {json.loads(line)["circuit"] for line in open(sys.argv[2])} if os.path.exists(sys.argv[2]) else set()
    with multiprocessing.Pool(arms.JOBS) as pool:
        for name in (n for n in names if n not in had):
            rows = pool.map(one, [(name, k, n) for n in NUDGES for k in KNOBS], 1)
            with open(sys.argv[2], "a") as file:
                file.write("".join(json.dumps(r) + "\n" for r in rows))
            print(name, flush=True)


def geometric(values):
    return math.exp(st.mean(math.log(max(v, 1e-9)) for v in values))


def work_at(error, curve):
    """Iterations at `error` on the line through `curve`'s (error, iterations), in logarithms, carried on past its ends."""
    curve = sorted(curve, reverse=True)
    (e0, n0), (e1, n1) = curve[0], curve[1]
    if error < e1:
        (e0, n0), (e1, n1) = curve[1], curve[2]
    if e0 <= e1 * 1.001:
        return None                                     # a shorter step does not lower this error
    return n0 * (n1 / n0) ** (math.log(error / e0) / math.log(e1 / e0))


def judge():
    table = {r["circuit"]: r for r in csv.DictReader(open(os.path.join(HERE, "circuits.tsv")), delimiter="\t") if r["kind"] not in ("meyer", "nodes")}
    old, runs, refused = collections.defaultdict(lambda: collections.defaultdict(list)), collections.defaultdict(lambda: collections.defaultdict(list)), collections.Counter()
    for line in open(sys.argv[3]):
        r = json.loads(line)
        if r["circuit"] in table and "rms" in r:
            old[r["circuit"]][r["arm"]].append(r)
    for line in open(sys.argv[2]):
        r = json.loads(line)
        if r["circuit"] in table:
            if "refused" in r:
                refused[r["circuit"], r["knob"], r["refused"]] += 1
            else:
                runs[r["circuit"]][r["knob"]].append(r)
    mean = lambda rows, what: st.mean(r[what] for r in rows)
    blind = {n for n, a in old.items() if a["care"] and mean(a["A"], "rms") > FLOOR and a["care"][0]["rms"] > BLIND * mean(a["A"], "rms")}
    print("says nothing:", *sorted(blind), "\n\n== the default's worst error less ngspice 47's, mV, where over 0.1 either way")
    for n, a in old.items():
        theirs = a["47"] or a["47 once"]
        if theirs and n not in blind and abs(apart := 1e3 * (mean(a["default"], "worst") - mean(theirs, "worst"))) > .1:
            print(f"   {n:22} {table[n]['kind']:9} {apart:+.3f} of {1e3 * mean(theirs, 'worst'):.3f}")
    kept = [n for n in runs if n not in blind and mean(runs[n]["default"], "rms") >= FLOOR and len(runs[n]) == len(KNOBS)]
    print("\nunder the floor:", *(n for n in runs if n not in blind and mean(runs[n]["default"], "rms") < FLOOR), "\nrefused:", dict(refused))
    kinds = list(dict.fromkeys(table[n]["kind"] for n in kept))
    ratio = lambda n, k, what: mean(runs[n][k], what) / max(mean(runs[n]["default"], what), 1e-12)
    for what in ("rms", "worst", "iterations"):
        print(f"\n== {what} over the default's, {len(kept)} circuits\n{'':14}{'all':>8}" + "".join(f"{k:>11}" for k in kinds))
        for knob in list(KNOBS)[1:]:
            of = collections.defaultdict(list)
            for n in kept:
                of[table[n]["kind"], table[n]["family"]].append(ratio(n, knob, what))
            of = {f: geometric(v) for f, v in of.items()}
            print(f"{knob:14}{geometric(of.values()):8.2f}" + "".join(f"{geometric([v for (kind, _), v in of.items() if kind == k]):11.2f}" for k in kinds))
    for knob in ("trtol 1", "reltol 1e-4"):
        of, lost = collections.defaultdict(list), []
        for n in kept:
            work = work_at(mean(runs[n][knob], "rms"), [(mean(runs[n][k], "rms"), mean(runs[n][k], "iterations")) for k in ("default", "step 1/2", "step 1/4")])
            if work is None:
                lost.append(n)
            else:
                of[table[n]["kind"], table[n]["family"]].append(mean(runs[n][knob], "iterations") / work)
        of = {f: geometric(v) for f, v in of.items()}
        print(f"\n== {knob}: iterations over a shorter longest step's at the same rms error: {geometric(of.values()):.2f} on the mean;", *(f"{k} {geometric([v for (kind, _), v in of.items() if kind == k]):.2f}" for k in kinds if any(kind == k for kind, _ in of)), "\n   left out, a shorter step does not lower the error:", *(lost or ["none"]))
    print("\n== each circuit: rms over the default's, then iterations\n" + f"{'':22}{'rms mV':>9}" + "".join(f"{k:>18}" for k in list(KNOBS)[1:]))
    for n in kept:
        print(f"{n:22}{1e3 * mean(runs[n]['default'], 'rms'):9.4f}" + "".join(f"{ratio(n, k, 'rms'):11.2f}{ratio(n, k, 'iterations'):7.2f}" for k in list(KNOBS)[1:]))


if __name__ == "__main__":
    {"run": run, "judge": judge}[sys.argv[1]]()
