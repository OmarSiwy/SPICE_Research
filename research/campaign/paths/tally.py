#!/usr/bin/env python3
"""Counts of cg-couple and cp-apply side by side, each priced (price.py; the price is logic_10k's and means nothing for
another circuit). Run in research/testbed.

    python3 ../campaign/paths/tally.py <case> <width,width> <variant> ...
A variant is `gmres` (cg-couple as it stands) or `apply`, `sweep` (r5w-W's
solves in a row) or `newton` (no window), with other ideas after plus signs (gmres+r5t-C5), then options as name=value after colons: apply:poly=1:learn=4.
Every run keeps ngspice's grid (strict=1) and publishes the point after the last update. `moved` 0: ngspice's own grid.
Needs only the deck and ngspice's own answer, not the fine run: the 10,000-transistor cases are made without it.
"""
import concurrent.futures
import json
import os
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "..", "..", "testbed")]
import cases  # noqa: E402
import price  # noqa: E402

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
BUILD = os.environ.get("BUILD", f"{DATA}/build")


def cycles():
    """sram_1k read, written and precharged four times: its four sources at one period of 1 ns, where the case has one cycle."""
    d = cases.describe("sram_1k")
    d.sources = [(n, p, m, ("pulse", tuple(kind[1][:-1]) + (1e-9,)) if kind[0] == "pulse" else kind, ac) for n, p, m, kind, ac in d.sources]
    return cases.compare.with_analysis(d, ("tran", 10e-12, 4e-9))


def ready(case):
    if case == "sram_1k_4c":
        shared = cases.describe
        cases.describe = lambda name: cycles() if name == case else shared(name)
    if case == "logic_clocked":                                     # the iterations batch's: ten periods of 400 ps
        import importlib.util
        spec = importlib.util.spec_from_file_location("iterations_own", os.path.join(HERE, "..", "iterations", "own.py"))
        own = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(own)
        shared_ = cases.describe
        cases.describe = lambda name: own.clocked() if name == case else shared_(name)
    if os.path.exists(f"{DATA}/cases/{case}.ngspice") and os.path.exists(f"{DATA}/cases/{case}.txt"):
        return
    cases.fine.make = lambda *_: {"points": 0}
    cases.digest = lambda path: ""
    cases.make(case, False, {})


def run(job):
    case, width, variant = job
    kind, *options = variant.split(":")
    kind, *more = kind.split("+")
    base = {"gmres": ["r5w-W", "cg-couple"], "apply": ["r5w-W", "cp-apply"], "sweep": ["r5w-W"], "newton": []}[kind]
    ideas = ",".join(base + more + ["ce-publish"])
    done = subprocess.run([f"{BUILD}/testbed", "tran", case, f"data={DATA}", f"ideas={ideas}", f"width={width}", "strict=1", "added=1", "by=block"] + options, capture_output=True, text=True)
    if done.returncode:
        return f"{case:15} {width:>3} {variant:32} {done.stderr.strip()[-120:]}"
    d = json.loads(done.stdout)
    c, n = d["counts"], d["notes"]
    applied, evals = int(n.get("applications", 0)), c["evaluations"] / d["size"]["devices"]
    set_ = dict(o.split("=") for o in options)
    mix = int(set_.get("mix", -1))
    krylov = 0 if mix >= 0 else int(n.get("krylov", applied))
    products = 0 if mix >= 0 else applied - krylov
    waits = c["rounds"] + krylov + int(n.get("polynomials", 0))
    ms = [sum(price.loop(card, c["rounds"], evals, krylov, products, int(set_.get("narrow", 0)), int(set_.get("passes", 2)), max(mix, 0)).values()) / 1e3 for card in price.ROWS]
    return (f"{case:15} {width:>3} {variant:32} {c['steps']:5} {c['rejected']:3} {c['rounds']:6} {evals:7.0f} {krylov:6} {products:6} {waits:6}  "
            f"{d['added']['worst']:.2e} {d['added']['rms']:.2e} {d.get('grid_moved', -1):8.2g} {int(n.get('polynomial_failed', 0)):4} {n.get('worst_left', 0):8.1e}"
            + (f"  narrow {n['narrow_evaluations'] / c['evaluations']:.2f}" if "narrow_evaluations" in n else "")
            + (f"  worst round {int(n['worst_round'])}, capped {int(n.get('capped', 0))}, given up {int(n.get('given_up', 0))}" if "cap" in set_ else "")
            + (f"  {ms[0]:5.1f} {ms[1]:5.1f}" if case == "logic_10k" else ""))


if __name__ == "__main__":
    case, widths, *variants = sys.argv[1:]
    ready(case)
    print(f"{'case':15} {'W':>3} {'variant':32} steps rej rounds   evals krylov  prods  waits  added: worst, rms     moved fail     left  H100, A100 ms", flush=True)
    with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("AT_ONCE", "4"))) as pool:
        for line in pool.map(run, [(case, w, v) for w in widths.split(",") for v in variants]):
            print(line, flush=True)
