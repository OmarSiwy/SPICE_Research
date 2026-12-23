#!/usr/bin/env python3
"""D-P10: may a kernel's time on a card be foretold from a count? BSIM4 on two cards: fit on one, foretell the other.

    python3 census.py [-> logs/census.txt]

Counts: 2,159 slots of the f64 pipe (../paths/shares.py), at the pipe's floors of the verdict CORE-46 (0.15 ns on an H100,
0.5 on an A100). Bytes: 5 inputs and 24 outputs of 8, and the spilled bytes written and read once (../card/kernel/run1.txt),
at the measured copy rate. Times: a transistor more, from the two largest launches of run1.txt.
"""
CARDS = {"H100": dict(time=.441, slots=.15, copy=2.95, spilled=504), "A100": dict(time=.754, slots=.5, copy=1.65, spilled=528)}
for c in CARDS.values():
    c["bytes"] = (29 * 8 + 2 * c["spilled"]) / c["copy"] / 1e3
for kind in ("slots", "bytes"):
    for known, other in (("A100", "H100"), ("H100", "A100")):
        a, b = CARDS[known], CARDS[other]
        guess = b[kind] * a["time"] / a[kind]
        print(f"{kind}: floor {a[kind]:.2f} ns on {known}, {a['time'] / a[kind]:.2f}x below the time; carried to {other}: {guess:.2f} ns against {b['time']} measured, off by {max(guess / b['time'], b['time'] / guess):.2f}x")
for name, c in CARDS.items():
    print(f"{name}: bytes at the copy rate alone, nothing fitted: {c['bytes']:.2f} ns against {c['time']}; without the spills {29 * 8 / c['copy'] / 1e3:.2f}")
