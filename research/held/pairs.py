#!/usr/bin/env python3
"""The core behind a held factor against the core with an exact one every iteration, on the testbed's cases.

    pairs.py counts <driver> [with=<pin>] [against=<pin>] [decks=<folder>] <case>...
        steps, iterations, what the held solves did, and how far the answers part, in shares of the added-error limit
    pairs.py times <old driver> <old with probe> <new driver> <new with probe> repeats=<n> [decks=<folder>] <case>...
        whole runs and regions, one worker, old and new back to back, each at its defaults (under timed.sh)

`with` is empty by default, so the planner chooses; `against` is linear=sparse_lu. The steps of both are the same, so what
the iteration adds to the error is the distance of the two answers. Its limit is the larger of ngspice's own distance from
its grid's converged solution and 1% of its total error; here the second alone, of the exact run against the fine table
($TESTBED_DATA/cases/<case>.fine), which is the stricter. A case without a table shows volts alone.
`decks` holds descriptions of cases that ../testbed/cases.py does not make: the layouts, from their settled start.
"""
import math
import os
import statistics
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path[:0] = [os.path.join(HERE, "..", "assembly"), os.path.join(HERE, "..", "campaign", "matrix")]
import runs  # noqa: E402
import unseen2  # noqa: E402,F401  (its circuits and those of ../campaign/evaluations/own.py by name)

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
SHOWN = ("evaluate", "assemble", "factor", "solve", "converge", "symbolic")
ROUNDING = 1e-9     # volts: a circuit that hardly moves has a total error of rounding, and no share of it means anything
own_write = runs.write


def take_decks(folder):
    def write(case, work):
        path = os.path.join(folder, case + ".txt")
        return path if os.path.exists(path) else own_write(case, work)
    if folder:
        runs.write = write


def total_error(case, out):
    """The worst error of a run at its own times against the fine table, on the watched nodes."""
    path = os.path.join(DATA, "cases", case + ".fine")
    if not os.path.exists(path) or not out["rows"]:
        return math.nan
    shape = np.fromfile(path, np.int64, 2)
    fine = np.fromfile(path, np.float64, offset=16).reshape(shape[0], shape[1] + 1)
    nodes = list(runs.testbed.describe(case).nodes) if case.partition("@")[0] not in ("digital_pll", "caravel_clocking", "gpio_control_block", "mgmt_protect") else [
        line.split()[1] for line in open(runs.write(case, None)) if line.startswith("node ")]
    rows = np.array(out["rows"])
    worst = 0.0
    for k, name in enumerate(out["columns"][1:], 1):
        node = name[2:-1] if name.startswith("v(") else None
        if node in nodes:
            worst = max(worst, float(np.max(np.abs(rows[:, k] - np.interp(rows[:, 0], fine[:, 0], fine[:, 1 + nodes.index(node)])))))
    return worst


def linear(out):
    return next(" ".join(line.split()[1:2] + line.split()[3:]) for line in out["plan"] if line.split()[0] == "linear")


def counts(driver, given, against, cases):
    failed = 0
    for case in cases:
        with tempfile.TemporaryDirectory() as work:
            a, b = runs.run(driver, case, work, against), runs.run(driver, case, work, given)
        x, y = a["steps"], b["steps"]
        steps = all(x[k] == y[k] for k in ("accepted", "rejected")) and a["status"] == b["status"]
        its = [sum(o["iterations"]) or 1 for o in (a, b)]
        near = abs(its[1] / its[0] - 1) <= .01
        apart = math.inf
        if len(a["rows"]) == len(b["rows"]) and a["rows"]:
            p, q = np.array(a["rows"]), np.array(b["rows"])
            nodes = [k for k, name in enumerate(a.get("columns", [])) if name.startswith("v(")] or list(range(p.shape[1]))
            apart = float(np.max(np.abs(p[:, nodes] - q[:, nodes]))) if np.array_equal(p.shape, q.shape) else math.inf
        error = total_error(case, a) if a["steps"]["accepted"] else math.nan
        share = 0.0 if apart < ROUNDING else apart / (.01 * error) if error else math.nan
        failed += not (steps and near and not share > 1)
        print(f"{case}: {linear(b)} | steps {'equal' if steps else f'DIFFER {x} {y}'} {y['accepted']}+{y['rejected']} | iterations {its[0]} {its[1]}{'' if near else ' OVER 1%'} | "
              f"apart {apart:.1e} V, total error {error:.1e}, share of the limit {share:.1e} | {b.get('krylov', '')}", flush=True)
    return failed


def times(old, old_probed, new, new_probed, repeats, cases):
    print("load", open("/proc/loadavg").read().strip())
    for case in cases:
        whole = {"old": [], "new": []}
        parts = {"old": {}, "new": {}}
        with tempfile.TemporaryDirectory() as work:
            for k in range(repeats):
                for side in ("old", "new") if k % 2 else ("new", "old"):
                    plain, probed = (old, old_probed) if side == "old" else (new, new_probed)
                    whole[side].append(runs.run(plain, case, work, ())["run_ns"][0] / 1e6)
                    for name, row in runs.run(probed, case, work, ())["regions"].items():
                        parts[side].setdefault(name, []).append(row[2] / 1e6)
        rows = {"run": whole} | {n: {s: parts[s].get(n, [0] * repeats) for s in parts} for n in SHOWN}
        rows["factor+solve"] = {s: [p + q for p, q in zip(parts[s]["factor"], parts[s]["solve"])] for s in parts}
        for name, of in rows.items():
            gains = sorted(p / q if q else math.nan for p, q in zip(of["old"], of["new"]))
            quarter = statistics.quantiles(gains, n=4) if repeats > 1 else [gains[0]] * 3
            print(f"{case} {name}: old {statistics.median(of['old']):.2f} ms (least {min(of['old']):.2f}), new {statistics.median(of['new']):.2f} ({min(of['new']):.2f}), "
                  f"old/new {quarter[1]:.3f} ({quarter[0]:.3f} to {quarter[2]:.3f}), of the least {min(of['old']) / min(of['new']) if min(of['new']) else math.nan:.3f}", flush=True)
    print("load", open("/proc/loadavg").read().strip())
    return 0


if __name__ == "__main__":
    words = [w for w in sys.argv[2:] if "=" not in w]
    options = dict(w.split("=", 1) for w in sys.argv[2:] if "=" in w)
    take_decks(options.get("decks"))

    def pins(name, otherwise):
        return tuple(p for p in options.get(name, otherwise).split(",") if p)

    match sys.argv[1:2]:
        case ["counts"]:
            sys.exit(1 if counts(words[0], pins("with", ""), pins("against", "linear=sparse_lu"), words[1:]) else 0)
        case ["times"]:
            sys.exit(times(*words[:4], int(options.get("repeats", 7)), words[4:]))
        case _:
            sys.exit(__doc__)
