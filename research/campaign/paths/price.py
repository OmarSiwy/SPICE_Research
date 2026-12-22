#!/usr/bin/env python3
"""The loop of ../card/kernel/loop.cu priced from counts, with parts of an application left out.

    python3 price.py                                        the counts already in the repository, as a check on ../card/bytes.txt
    python3 price.py <rounds> <evaluations a device> <Krylov applications> [polynomial products] [narrow] [passes] [mixed]

Measured rows: launches, waits and evaluation from run 1 (../card/kernel/run1.txt), copy at 1 GiB and one dependent step of
a chain from r4 gpu (T3, T5). Bytes: every load and store of the written kernels, as ../card/bytes.py counts them, for
logic_10k. NOT measured: scattered reads, every kernel but the evaluation. A price here ranks variants of one loop; it does
not say what the loop takes, and nothing is closed on a margin smaller than the 1.2x between its two byte counts.
"""
import sys

import numpy as np

ROWS = {  # copy bytes/us, launch, wait, one dependent step, us; evaluation (transistors, us)
    "H100": dict(copy=2.95e6, launch=3.33, wait=6.9, step=.106, evaluation=[(1, 24.5), (4096, 26.5), (16384, 26.8), (65536, 45.9), (163840, 91.0), (327680, 163.4), (655360, 309.6), (1048576, 483.2)]),
    "A100": dict(copy=1.65e6, launch=3.95, wait=5.9, step=.141, evaluation=[(1, 27.2), (4096, 29.5), (16384, 32.8), (65536, 73.6), (163840, 149.5), (327680, 276.0), (655360, 525.7), (1048576, 822.3)]),
}
UNKNOWNS, DEVICES, ENTRIES, BLOCKS = 5222, 10444, 28284, 3000      # logic_10k (../card/bytes.txt, couple-2.txt)
ROUND_BYTES = 424e6 / 26.3                                          # a step of the window, less the update from Z, below


def loop(card, rounds, evals, krylov, products=0, narrow=0, passes=2, mixed=0):
    """us by part. krylov: applications with Gram-Schmidt and a wait; products: applications without; mixed: rounds of
    Anderson mixing over so many earlier rounds (one application of the preconditioner, no product)."""
    r, w = ROWS[card], evals / rounds
    n, e, b = UNKNOWNS, ENTRIES, BLOCKS
    held = max(krylov / rounds, 1)
    one = lambda bit: .5 if narrow & bit else 1.                     # f32 in place of f64
    precondition = (b * 64 + n * 24) * one(2)
    product = (e * 24 + n * 16) * one(4)
    through_time = n * 40 * one(4)
    gram = passes * n * ((held + 1) / 2 * 24 * (.5 * one(1) + .5) + 16)    # half of a pass reads the basis, half is w itself
    vectors = w / r["copy"]
    parts = dict(
        evaluation=rounds * float(np.interp(DEVICES * w, *zip(*r["evaluation"]))),
        rounds=rounds * (27 * r["launch"] + 3 * r["wait"] + 6 * w * r["step"] + ROUND_BYTES * vectors),
        launches=krylov * ((3 + 2 * passes) * r["launch"] + r["wait"]) + products * 3 * r["launch"],
        chains=(krylov + products) * 4 * w * r["step"],
        bytes=(krylov * (precondition + product + through_time + gram) + products * (precondition + product + through_time + 24 * n)) * vectors)
    if mixed or krylov + products == 0:
        parts["launches"] += rounds * 4 * r["launch"]
        parts["chains"] += rounds * 2 * w * r["step"]
        parts["bytes"] += rounds * (precondition + 2 * n * (24 * mixed + 16)) * vectors
    return parts


def show(name, *counts, **options):
    for card in ROWS:
        p = loop(card, *counts, **options)
        print(f"{name:44} {card}: " + ", ".join(f"{k} {v / 1e3:5.1f}" for k, v in p.items()) + f"; ALL {sum(p.values()) / 1e3:5.1f} ms")


if __name__ == "__main__":
    if len(sys.argv) > 3:
        v = [float(x) for x in sys.argv[1:]]
        show(" ".join(sys.argv[1:]), *v[:4], **dict(zip(("narrow", "passes", "mixed"), map(int, v[4:]))))
    else:
        show("written loop (22.8 and 33.5 in bytes.txt)", 25, 657, 192)
        for width, stop, *counts in ((32, "1e-3", 23, 649, 175), (32, "1e-2", 27, 824, 131), (32, "1e-1", 33, 1006, 83), (64, "1e-3", 19, 947, 136), (64, "1e-1", 24, 1273, 56), (16, "1e-3", 36, 522, 277), (16, "1e-1", 42, 647, 112)):
            show(f"W {width} stop {stop}", *counts)
        for name, options in (("f32 basis", dict(narrow=1)), ("f32 inverses", dict(narrow=2)), ("f32 matrices", dict(narrow=4)), ("f32 all", dict(narrow=7)), ("one pass", dict(passes=1)), ("f32 all, one pass", dict(narrow=7, passes=1))):
            show("bound, W 32 stop 1e-3, " + name, 23, 649, 175, **options)
        show("bound, polynomial of the same degree", 23, 649, 0, 175)
        for rounds in (40, 45, 50):
            show(f"one evaluation an application, {rounds} rounds", rounds, rounds * 28.2, 0)
