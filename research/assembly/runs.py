#!/usr/bin/env python3
"""Whole runs of the core with the nodes ideal sources fix in the matrix and without them, on the testbed's cases.

    runs.py decks <folder> <case>...                                  their descriptions, for assembly-driver
    runs.py counts <driver> [reference=<driver of main>] <case>...    iterations, steps and the distance of the answers
    runs.py times <driver> <driver with the probe> repeats=<n> <case>...
                                      milliseconds a run and a region, one worker, the two in turn (under timed.sh)

The drivers are research/vs-ngspice's; the cases those of ../testbed/cases.py, 64 nodes at most watched.
"""
import math
import os
import statistics
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
for folder in ("vs-ngspice", "testbed"):
    sys.path.insert(0, os.path.join(HERE, "..", folder))
import compare  # noqa: E402
import cases as testbed  # noqa: E402

WATCHED = 64        # what the driver takes
PINS = {"whole": ("unknowns=whole",), "reduced": ()}
SHOWN = ("evaluate", "assemble", "factor", "solve", "converge", "symbolic")


def write(case, work):
    path = os.path.join(work, case + ".txt")
    if not os.path.exists(path):
        d = testbed.describe(case)
        nodes = list(d.nodes)
        d.watch = nodes if len(nodes) <= WATCHED else [nodes[k * len(nodes) // WATCHED] for k in range(WATCHED)]
        with open(path, "w") as out:
            out.write(d.core_text())
    return path


def run(driver, case, work, pins):
    answers = os.path.join(work, "answers")
    done = subprocess.run([driver, write(case, work), answers, "workers=1", "repeats=1", *pins], capture_output=True, text=True, check=False)
    if done.returncode:
        raise SystemExit(f"{case} {pins}: {done.stderr[-2000:]}")
    with open(answers) as handle:
        return compare.parse_core(handle.read())


def chosen(out):
    """The plan's unknowns, and its reason."""
    return next(" ".join(line.split()[1:]) for line in out["plan"] if line.split()[0] == "unknowns")


def counts(driver, reference, cases):
    failed = 0
    for case in cases:
        with tempfile.TemporaryDirectory() as work:
            whole, reduced = (run(driver, case, work, PINS[k]) for k in PINS)
            before = run(reference, case, work, ()) if reference else None
        keys = ("status", "iterations", "steps", "continuation", "points")
        same = all(whole.get(k) == reduced.get(k) for k in keys)
        worst = 0.0
        if len(whole["rows"]) == len(reduced["rows"]):
            for a, b in zip(whole["rows"], reduced["rows"]):
                worst = max([worst, *(abs(p - q) if math.isfinite(p - q) else math.inf for p, q in zip(a, b))])
        else:
            worst = math.inf
        bits = "" if before is None else f", main's bits {'kept' if before['rows'] == whole['rows'] and before['steps'] == whole['steps'] else 'CHANGED'}"
        failed += not same or not chosen(whole).startswith("whole") or "CHANGED" in bits
        print(f"{case}: {chosen(reduced)}, counts {'equal' if same else 'DIFFER'} {reduced.get('steps')} iterations {reduced.get('iterations')}, answers within {worst:.2e}{bits}", flush=True)
        if not same:
            print("  whole:", {k: whole.get(k) for k in keys})
    return failed


def times(release, probed, repeats, cases):
    print("load", open("/proc/loadavg").read().strip())
    for case in cases:
        total = {k: [] for k in PINS}
        region = {k: {} for k in PINS}
        with tempfile.TemporaryDirectory() as work:
            for k in range(repeats):
                for pin in list(PINS)[:: 1 if k % 2 else -1]:
                    total[pin].append(run(release, case, work, PINS[pin])["run_ns"][0] / 1e6)
                    for name, row in run(probed, case, work, PINS[pin])["regions"].items():
                        region[pin].setdefault(name, []).append(row[2] / 1e6)
        for name, (a, b) in ({"run": (total["whole"], total["reduced"])} | {n: (region["whole"].get(n, [0]), region["reduced"].get(n, [0])) for n in SHOWN}).items():
            pairs = sorted(q / p if p else math.nan for p, q in zip(a, b))
            at = [pairs[min(len(pairs) - 1, int(f * len(pairs)))] for f in (0.25, 0.5, 0.75)]
            print(f"{case} {name}: whole {statistics.median(a):.3f} ms (least {min(a):.3f}, most {max(a):.3f}), reduced {statistics.median(b):.3f} ({min(b):.3f}, {max(b):.3f}), "
                  f"a pair's ratio {at[1]:.3f} (quartiles {at[0]:.3f} to {at[2]:.3f}), of the least {min(b) / min(a) if min(a) else math.nan:.3f}", flush=True)
    print("load", open("/proc/loadavg").read().strip())
    return 0


if __name__ == "__main__":
    words = [w for w in sys.argv[2:] if "=" not in w]
    options = dict(w.split("=", 1) for w in sys.argv[2:] if "=" in w)
    match sys.argv[1:2]:
        case ["decks"]:
            os.makedirs(words[0], exist_ok=True)
            for name in words[1:]:
                write(name, words[0])
        case ["counts"]:
            sys.exit(1 if counts(words[0], options.get("reference"), words[1:]) else 0)
        case ["times"]:
            sys.exit(times(words[0], words[1], int(options.get("repeats", 7)), words[2:]))
        case _:
            sys.exit(__doc__)
