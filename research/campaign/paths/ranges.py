#!/usr/bin/env python3
"""The card's loop priced as a range, for five circuits: python3 ranges.py <log of tally.py> ...

Counts come from the logs: cg-couple at 1e-3 (gmres) against the kept polynomial with its cap (stop=1e-2, cap=24).
  measured   launches, waits and evaluation, on real cards (../card/kernel/run1.txt); the same at both ends
  counted    everything else. Low end: every byte once, in order, at the copy rate; a step of a chain through time as one
             replay step, 0.106 and 0.141 us (r4 gpu T5), plus a block's own row of dependent multiply-adds (4.1 and 4.8 ns)
             High end: every scattered 8 bytes a 32-byte sector, nothing found in a cache; a step of a block of over two
             unknowns as one step of a card's factor, 1.6 and 2.0 us (ES-M0), in the walk and in the inversion alike
Blocks of over two unknowns are walked by as many threads as they have unknowns, with their dense inverse. No such kernel is
written: loop.cu takes blocks of two. Resistors and capacitors are not in it either. An earlier price of this kind was 6 times
too low on a CPU; nothing here says it cannot be again.
"""
import re
import sys

import numpy as np

import price
import sizes

FMA, STEP = {"H100": .0041, "A100": .0048}, {"H100": 1.6, "A100": 2.0}


def loop(card, z, rounds, evals, krylov, products, light):
    """(measured ms, counted low, counted high). light: solve stored in f32, one pass of Gram-Schmidt."""
    r, w = price.ROWS[card], evals / rounds
    n, d, e, big = z["unknowns"], z["devices"], z["entries"], z["largest"] > 2
    half, passes = (.5, 1) if light else (1., 2)
    per = max(krylov / rounds, 1) if not light else 10          # vectors in a round that runs GMRES
    applied = krylov + products
    launches = rounds * 27 + krylov * (3 + 2 * passes) + products * 3
    measured = launches * r["launch"] + (3 * rounds + krylov) * r["wait"] + rounds * float(np.interp(d * w, *zip(*r["evaluation"])))
    # bytes a step of the window, as ../card/bytes.py lists them: in order, scattered
    round_in, round_far = d * 922 + n * 125 + e * 16 + z["blocks"] * 64, d * 232 + n * 72 + z["free"] * 32 + z["items"] * 8 + z["blocks"] * 64
    blocks = z["squares"] * 16 if big else z["blocks"] * 64
    apply_in = (blocks + e * 16 + n * 56) * half
    apply_far = (n * 24 + e * 8) * half
    gram = passes * n * ((per + 1) / 2 * 24 * (.5 * half + .5) + 16)
    move = lambda far: (rounds * (round_in + far * round_far) + applied * (apply_in + far * apply_far) + krylov * gram + products * 24 * n) * w / r["copy"]
    m = z["largest"]
    walk = lambda step: applied * w * (2 * r["step"] + (2 * step if big else 2 * r["step"]))
    invert = lambda step: rounds * (m * step + 2 * z["squares"] * m * w / 17e6) if big else 0
    low = move(1) + walk(r["step"] + m * FMA[card]) + invert(2 * r["step"]) + rounds * 6 * w * r["step"]
    high = move(4) + walk(STEP[card]) + invert(STEP[card]) + rounds * 6 * w * r["step"]
    return measured / 1e3, low / 1e3, high / 1e3


if __name__ == "__main__":
    print(f"{'case':15} {'W':>3} {'solve':10} {'rounds':>6} {'waits':>6} | H100 ms: measured + counted = range | A100")
    for log in sys.argv[1:]:
        for line in open(log):
            f = line.split()
            if len(f) < 9 or not f[1].isdigit() or f[0] not in ("logic_10k", "tran_chain_10k", "sram_10k", "ring_10k", "tran_post_2k"):
                continue
            light = f[2].endswith("cap=24:stop=1e-2")
            if f[2] != "gmres" and not light:
                continue
            rounds, evals, krylov, products, waits = int(f[5]), float(f[6]), int(f[7]), int(f[8]), int(f[9])
            out = []
            for card in price.ROWS:
                a, b, c = loop(card, sizes.sizes(f[0]), rounds, evals, krylov, products, light)
                out.append(f"{a:5.1f} + {b:5.1f} to {c:6.1f} = {a + b:5.0f} to {a + c:4.0f}")
            print(f"{f[0]:15} {f[1]:>3} {'polynomial' if light else 'GMRES':10} {rounds:6} {waits:6} | " + " | ".join(out))
