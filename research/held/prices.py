#!/usr/bin/env python3
"""The prices that choose held or exact (`src/session/plan/holding.zig`): what they are fitted on, the fit, and the choice each makes.

    prices.py decks <folder> fit | unseen | long      the circuits of the fit, those it never saw, layouts stretched, as descriptions; prints their names
    prices.py collect <driver> <out.json> repeats=<n> decks=<folder> <case>...    pinned held and pinned exact, one worker, in turn (timed.sh)
    prices.py judge <driver> <driver before> repeats=<n> decks=<folder> <case>...    each program's own choice, one worker, back to back
    prices.py show <out.json> [<constants>]    the choice of the constants, what they price and what was measured

The driver is vs-ngspice's with the probe, from a build that prints the counts the prices read (`features ...` on its
standard error). Constants: sweep=, matrix=, vector=, entry=, pair=, operation=, unknown=, directions=. Times are nanoseconds.
"""
import json
import math
import os
import statistics
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "vs-ngspice"))
import compare  # noqa: E402

SIDES = {"held": "linear=held_factor", "exact": "linear=sparse_lu"}
HF5 = {"sweep": 1.7, "matrix": 1.4, "vector": .35, "entry": 2.8, "pair": .25, "operation": .8, "unknown": 9., "directions": 6.}
VECTORS = 20        # vector entries an unknown takes part in, a direction


LAYOUTS = {"fit": ["digital_pll", "caravel_clocking"], "unseen": ["gpio_control_block", "mgmt_protect"],
           "long": [f"{name}@{times}" for name in ("digital_pll", "caravel_clocking") for times in (10, 30)]}       # made by decks.py


def decks(folder, which):
    for name in ("matrix", "evaluations"):
        sys.path.insert(0, os.path.join(HERE, "..", "campaign", name))
    sys.path.insert(0, os.path.join(HERE, "..", "assembly"))
    import own
    import runs
    import unseen2
    groups = ("quiet", "busy", "truncation", "linear", "shuffled", "large", "edges", "big", "gain", "attack")
    seen = [case for group in groups for side in own.cases.GROUPS[group] for case in side]
    cases = {"fit": list(dict.fromkeys(seen)), "unseen": [*own.UNSEEN, *unseen2.UNSEEN], "long": []}[which]
    for case in cases:
        runs.write(case, folder)
    print(*cases, *LAYOUTS[which])


def once(driver, deck, pin, work):
    answers = os.path.join(work, "answers")
    done = subprocess.run([driver, deck, answers, "workers=1", "repeats=1", pin], capture_output=True, text=True, check=False)
    if done.returncode:
        raise SystemExit(f"{deck} {pin}: {done.stderr[-1000:]}")
    with open(answers) as handle:
        out = compare.parse_core(handle.read())
    counts = next(line.split()[1:] for line in done.stderr.splitlines() if line.startswith("features "))
    return out, {k: int(v) for k, v in (w.split("=") for w in counts)}


def collect(driver, path, options, cases):
    rows = json.load(open(path)) if os.path.exists(path) else {}
    for case in cases:
        took, row, points = {side: [] for side in SIDES}, {}, []
        with tempfile.TemporaryDirectory() as work:
            for k in range(int(options.get("repeats", 3))):
                for side in list(SIDES)[:: 1 if k % 2 else -1]:
                    out, counts = once(driver, os.path.join(options["decks"], case + ".txt"), SIDES[side], work)
                    whole, linear, symbolic = measured(out)
                    took[side].append((linear, whole, symbolic))
                    if side == "exact":
                        points.append(before_the_steps(out))
                    if side == "held":
                        row |= {"counts": counts, "krylov": out.get("krylov", ""), "iterations": sum(out["iterations"])}
        for side, times in took.items():
            row[side] = {"linear": statistics.median(t[0] for t in times), "run": statistics.median(t[1] for t in times), "symbolic": statistics.median(t[2] for t in times),
                         "spread": max(t[0] for t in times) / min(t[0] for t in times)}
        # The operating point is solved exactly on both sides, and is no part of the choice.
        point = statistics.median(points)
        for side in SIDES:
            row[side]["linear"] -= point
        rows[case] = row | {"point": point}
        json.dump(rows, open(path, "w"), indent=1)
        print(f"{case}: exact over held {row['exact']['linear'] / row['held']['linear']:.2f} in factor and solve, {row['exact']['run'] / row['held']['run']:.2f} whole", flush=True)


def measured(out):
    region = {name: value[2] for name, value in out["regions"].items()}
    return out["run_ns"][0], region.get("factor", 0) + region.get("solve", 0), region.get("symbolic", 0)


def before_the_steps(out):
    """Of a run on the exact solver: what the operating point's factors and solves took, by the region's mean call."""
    iterations, spent = sum(out["iterations"]), 0.
    for name in ("factor", "solve"):
        calls, _, nanoseconds = out["regions"][name]
        spent += nanoseconds * max(0, calls - iterations) / max(1, calls)
    return spent


def judge(now, before, options, cases):
    """Whole runs, and factor and solve, where the choice or a count moved; a case where none did runs the same code."""
    gains, failed = [], []
    for case in cases:
        took = []
        with tempfile.TemporaryDirectory() as work:
            for k in range(int(options.get("repeats", 7))):
                pair = {}
                for name, driver in (("before", before), ("now", now))[:: 1 if k % 2 else -1]:
                    answers = os.path.join(work, "answers")
                    subprocess.run([driver, os.path.join(options["decks"], case + ".txt"), answers, "workers=1", "repeats=1"], check=True, capture_output=True)
                    with open(answers) as handle:
                        pair[name] = compare.parse_core(handle.read())
                a, b = pair["before"], pair["now"]
                took.append([measured(out) for out in (a, b)])
                if k == 0 and a["rows"] == b["rows"] and a["steps"] == b["steps"] and a.get("krylov") == b.get("krylov"):
                    break
        choices = [next(line.split()[1] for line in out["plan"] if line.split()[0] == "linear") for out in (a, b)]
        if len(took) == 1 < int(options.get("repeats", 7)):
            print(f"{case}: {choices[1]}, the same counts and bits; symbolic {took[0][0][2] / 1e6:.2f} and {took[0][1][2] / 1e6:.2f} ms", flush=True)
            continue
        ratios = [sorted(p[0][of] / p[1][of] if p[1][of] else math.nan for p in took) for of in range(3)]
        text = ", ".join(f"{name} {statistics.median(r):.3f} ({r[len(r) // 4]:.3f} to {r[-1 - len(r) // 4]:.3f})" for name, r in zip(("run", "factor and solve", "symbolic"), ratios))
        gains.append(statistics.median(ratios[0]))
        steps = all(a["steps"][k] == b["steps"][k] for k in ("accepted", "rejected"))
        if gains[-1] < .97 or not steps:
            failed.append(case)
        its = [sum(out["iterations"]) for out in (a, b)]
        print(f"{case}: {choices[0]} -> {choices[1]}; before over now: {text}; run {statistics.median(p[0][0] for p in took) / 1e6:.1f} -> {statistics.median(p[1][0] for p in took) / 1e6:.1f} ms; "
              f"steps {'equal' if steps else 'DIFFER'}, iterations {its[0]} {its[1]} | {b.get('krylov', '')}", flush=True)
    mean = math.exp(sum(map(math.log, gains)) / len(gains)) if gains else 1
    print(f"{len(gains)} of {len(cases)} moved, geometric mean of their whole runs {mean:.3f}; slower than 3% or other steps: {' '.join(failed) or 'none'}")


def exact_price(c, k):
    prices = [k["entry"] * c["lu"] + k["pair"] * c["pairs"]]
    if c["dlu"]:
        prices.append(k["entry"] * c["dlu"] + k["pair"] * c["dpairs"])
    if c["lanes"]:
        prices.append(k["operation"] * c["ops"] + k["unknown"] * c["n"])
    return min(prices)


def held_price(c, k):
    return k["directions"] * (k["sweep"] * c["held"] + k["matrix"] * c["nnz"] + k["vector"] * VECTORS * c["n"])


def krylov(row):
    line = row["krylov"]
    return line if isinstance(line, dict) else {a: int(b) for a, b in (w.split("=") for w in line.split() if "=" in w)}


def show(rows, k):
    """One line a case: what an iteration costs on each side, measured and priced, and whether the choice is the measured one."""
    print(f"{'case':28s} {'n':>6s} {'nnz/n':>5s} {'held/n':>6s} {'dirs':>5s} | {'exact us':>8s} {'priced':>7s} | {'held us':>8s} {'priced':>7s} | {'measured':>8s} {'priced':>6s} whole")
    lost = {True: 0., False: 0.}
    for case, row in sorted(rows.items(), key=lambda item: item[1]["exact"]["linear"] / item[1]["held"]["linear"]):
        c, solves = row["counts"], max(1, row["iterations"])
        exact, held = exact_price(c, k), held_price(c, k)
        gain, priced = row["exact"]["linear"] / row["held"]["linear"], exact / held
        holds = priced > 1
        whole = row["exact"]["run"] / row["held"]["run"]
        lost[holds] += math.log(whole)
        wrong = "" if (gain > 1) == holds else "  <-- " + ("held, and slower" if holds else "exact, and slower")
        print(f"{case:28s} {c['n']:6d} {c['nnz'] / c['n']:5.1f} {c['held'] / c['n']:6.1f} {krylov(row).get('iterations', 0) / solves:5.1f} | {row['exact']['linear'] / solves / 1e3:8.2f} {exact / 1e3:7.2f} | "
              f"{row['held']['linear'] / solves / 1e3:8.2f} {held / 1e3:7.2f} | {gain:8.2f} {priced:6.2f} {whole:5.2f}{wrong}")
    print(f"sum of log(exact over held), whole runs: {lost[True]:.3f} where held is chosen, {lost[False]:.3f} where exact is")


def main():
    words, options = [w for w in sys.argv[2:] if "=" not in w], dict(w.split("=", 1) for w in sys.argv[2:] if "=" in w)
    match sys.argv[1:2]:
        case ["decks"]:
            decks(words[0], words[1])
        case ["collect"]:
            collect(words[0], words[1], options, words[2:])
        case ["judge"]:
            judge(words[0], words[1], options, words[2:])
        case ["show"]:
            show({k: v for path in words for k, v in json.load(open(path)).items()}, HF5 | {k: float(v) for k, v in options.items()})
        case _:
            sys.exit(__doc__)


if __name__ == "__main__":
    main()
