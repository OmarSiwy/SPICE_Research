#!/usr/bin/env python3
"""A deck that is one kind of card over and over, on standard output: what grows with the square of its count shows between two of them.

    python3 rows.py <kind> <count> > deck.cir

`coils` in a row; `h`, currents felt by H, all in one batch; `poly`, the same by a formula, where `sparse_lu.transversal.match`
grows with the square (26 December 2026, 86% of 1,690 million instructions at 10,000); `save`, every node of a row of resistors by a
`.save` of its own; `inside`, a value inside each of as many transistors.
"""
import sys

KINDS = {
    "coils": ("v1 n0 0 1\n", lambda k: f"l{k} n{k} n{k + 1} 1n\n", "rl n{n} 0 1k\n", None),
    "h": ("v1 a 0 1\nr0 a 0 1k\n", lambda k: f"h{k} b{k} 0 v1 1k\nr{k}x b{k} 0 1k\n", "", None),
    "poly": ("v1 a 0 1\nr0 a 0 1k\n", lambda k: f"h{k} b{k} 0 poly(1) v1 0 1k\nr{k}x b{k} 0 1k\n", "", None),
    "save": ("v1 n0 0 1\n", lambda k: f"r{k} n{k} n{k + 1} 1\n", "rl n{n} 0 1k\n", lambda k: f".save v(n{k})\n"),
    "inside": ("vd d 0 1\nvg g 0 1\n.model n nmos vto=0.5 kp=1e-4\n", lambda k: f"m{k} d g 0 0 n w=1u l=1u\n", "", lambda k: f".save @m{k}[gm]\n"),
}

if len(sys.argv) != 3 or sys.argv[1] not in KINDS:
    raise SystemExit(__doc__)
count = int(sys.argv[2])
head, card, foot, save = KINDS[sys.argv[1]]
sys.stdout.write(f"{count} {sys.argv[1]}\n{head}{''.join(map(card, range(count)))}{foot.format(n=count)}{''.join(map(save, range(count))) if save else ''}.op\n.end\n")
