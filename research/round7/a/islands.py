#!/usr/bin/env python3
"""`islands`: six blocks of random logic, each behind its own supply resistor, of which one switches at a time.

    python3 ../round7/a/islands.py [case ...]        in research/testbed: decks and ngspice's own runs, no fine run

Block k's eight inputs rise and fall once between k and k + 1 halves of a nanosecond; 3 ns in steps of at most 10 ps. A net of
one block couples to the next block's by 0.2 fF at sixty places, so that the sleeping hear the awake.
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path[:0] = [os.path.join(HERE, "..", "..", "testbed")]
import cases  # noqa: E402

compare = cases.compare


def islands(blocks=6, layers=8, width=20):
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    named = []
    for k in range(blocks):
        b = compare.logic(layers, width, seed=k + 1)
        name = lambda n, k=k: "0" if n == "0" else f"b{k}_{n}"
        d.r("vdd", name("vdd"), 2.0)
        d.c(name("vdd"), "0", 300e-15)
        for at in range(8):
            d.vpulse(f"v{k}_{at}", name(f"p{at}"), "0", 0.0, compare.SUPPLY, (k * .5 + .03 + .015 * at) * 1e-9, 20e-12, 20e-12, .2e-9, 1.0)
        for card, *nodes in b.transistors:
            d.transistors.append((card, *(d.node(name(n)) for n in nodes)))
        named.append([name(f"g{layer}_{i}") for layer in range(layers) for i in range(width)])
    pick = random.Random(7)
    for k in range(blocks):
        for _ in range(60):
            d.c(pick.choice(named[k]), pick.choice(named[(k + 1) % blocks]), .2e-15)
    d.watch = ["b0_g7_0"]
    return compare.with_analysis(d, ("tran", 10e-12, 3e-9))


def ready(case):
    if case == "islands":
        shared = cases.describe
        cases.describe = lambda name: islands() if name == case else shared(name)
    base = f"{cases.DATA}/cases/{case}"
    if not (os.path.exists(base + ".ngspice") and os.path.exists(base + ".txt")):
        cases.fine.make = lambda *_: {"points": 0}
        cases.digest = lambda path: ""
        cases.make(case, False, {})


if __name__ == "__main__":
    for case in sys.argv[1:] or ["islands"]:
        ready(case)
        t = cases.read_table(f"{cases.DATA}/cases/{case}.ngspice")
        print(f"{case}: {t.shape[1] - 1} nodes, {t.shape[0] - 1} steps to {t[-1, 0] * 1e9:.2f} ns", flush=True)
