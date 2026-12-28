#!/usr/bin/env python3
"""Trial C by evaluations: python3 -I ladder.py <with counts.patch> <with the ladder's patch>
The second does not print its check, which runs as in the first wherever the ladder has not ended by itself: those evaluations are added from there.
A line a deck: the evaluations of each device in the balance and in its check, before and with the ladder; and its levels as K:rounds/Krylov steps."""
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import count  # noqa: E402
import decks  # noqa: E402

shares = []
print(f"{'deck':44}{'kind':11}{'before':>8}{'after':>8}{'ratio':>7}  levels")
for name, kind, deck, tone, harmonics in decks.every():
    made = []
    for program in sys.argv[1:3]:
        _, text = count.counted(program, deck, f".hb {tone} {harmonics}")
        made.append((sum(int(samples) for samples in re.findall(r"HB n=\d+ S=(\d+) round", text)), sum(map(int, re.findall(r"AGAIN steps=\d+ newton=(\d+)", text))), text))
    (before, check, _), (after, _, text) = made
    before, after = before + check, after + (0 if "ended=true" in text else check)
    levels = " ".join(f"{k}:{rounds}/{krylov}" for k, rounds, krylov in re.findall(r"LADDER K=(\d+) rounds=(\d+) krylov=(\d+)", text))
    tails = " ".join(re.findall(r"tail=(\S+)", text))
    shares.append((kind, after / before))
    print(f"{name:44}{kind:11}{before:8}{after:8}{after / before:7.2f}  {levels}  tails {tails}", flush=True)
driven = [share for kind, share in shares if kind not in ("linear", "oscillator")]
print(f"evaluations over before: {np.median(driven):.2f} on the median of {len(driven)} driven nonlinear decks (the corpus' linear ones among them)")
