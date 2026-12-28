#!/usr/bin/env python3
"""Two programs against the same equations solved fully: python3 -I nearer.py <before> <after> [part of a name]
For each `.hb` of decks.py whose answers differ: how far each is from `<after>`'s own answer at reltol 1e-9, over the largest value of a column. What the harmonics
themselves leave out is the same for both and is not in it."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import beside  # noqa: E402
import decks  # noqa: E402

FULLY = ".options reltol=1e-9 vntol=1e-13 abstol=1e-16 itl1=300\n"
worse = 0
print(f"{'deck':44}{'before':>10}{'after':>10}  from the equations solved fully")
for name, kind, deck, tone, harmonics in decks.every():
    if len(sys.argv) > 3 and sys.argv[3] not in name:
        continue
    card = f".hb {tone} {harmonics}"
    (_, one, had), (_, two, has) = (beside.ran(program, deck, card) for program in sys.argv[1:3])
    if one == two or not (had or has):
        continue
    _, full, solved = beside.ran(sys.argv[2], deck + FULLY, card)
    if not solved:
        print(f"{name:44} not solved fully; an answer before: {had}, after: {has}")
        continue
    before, after = (beside.apart(full, raw) if fine else float("inf") for raw, fine in ((one, had), (two, has)))
    worse += after > max(before, 1e-3)
    print(f"{name:44}{before:10.1e}{after:10.1e}", flush=True)
print(f"{worse} further than before and than 1e-3")
