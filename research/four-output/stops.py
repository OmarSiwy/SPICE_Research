#!/usr/bin/env python3
"""The circuits that could deceive a stop on a repeated state, beside the ones where only the steps' places differ (line C of KILL.md): stops.py <circuit-spice> [places]    (needs numpy)
Per circuit and number of periods: where the state alone stops it at a share of 0.01, whether the sources repeat, and how far each node's harmonics then are from the full run's, by today's rule and by the bend.
`places`: the state after two periods against that after one, over its tolerance, where the steps do not land on a period, read by the line, the bend and the cubic."""
import sys

import numpy as np

import rules

NMOS = rules.decks.NMOS
STAGE = "vdd v 0 1.1\nrg i g 1k\nm1 d g 0 0 n w=2u l=0.1u\nrl v d 5k\ncl d 0 5f\n"
CASES = [    # name, deck, tone, periods, do all sources repeat with the tone
    ("clocked pair", next(c[2] for c in rules.decks.every() if c[0].startswith("clocked pair")), 1e8, (5, 20), True),
    ("Gilbert cell", next(c[2] for c in rules.decks.every() if c[0].startswith("Gilbert cell,")), 1e8, (5, 20), True),
    ("slow bias: 100 periods through a coupling capacitor", NMOS + STAGE + "vin s 0 sin(0 0.1 100meg)\ncc s i 100p\nrb1 v i 20k\nrb2 i 0 20k\n", 1e8, (5, 20, 200), True),
    ("the same with its bias off by 50 mV at the start", NMOS + STAGE + "vin s 0 sin(0 0.1 100meg)\ncc s i 100p\nrb1 v i 20k\nrb2 i 0 20k\nikick 0 i pulse(0 5m 0 1p 1p 1n 1)\n", 1e8, (5, 20, 200), True),
    ("beat: a second tone at 101 MHz", NMOS + STAGE + "vin s 0 sin(0.5 0.05 100meg)\nvi2 i s sin(0 0.05 101meg)\n", 1e8, (5, 20), False),
    ("half the tone: a sine of 50 MHz beside it", NMOS + STAGE + "vin s 0 sin(0.5 0.05 100meg)\nvi2 i s sin(0 0.05 50meg)\n", 1e8, (5, 20), False),
    ("a pulse that comes in period 15", NMOS + STAGE + "vin s 0 sin(0.5 0.1 100meg)\nvi2 i s pulse(0 0.1 142n 1n 1n 1u)\n", 1e8, (5, 20), False),
    ("an oscillator beside it that starts by itself", NMOS + STAGE + "vin i 0 sin(0.5 0.1 100meg)\nl1 x 0 2.4n\nc1 x 0 1p\nb1 x 0 i='-20m*v(x)+5m*v(x)*v(x)*v(x)'\nrk d x 1meg\n", 1e8, (5, 20), True),
    ("the same, beside and not coupled", NMOS + STAGE + "vin i 0 sin(0.5 0.1 100meg)\nl1 x 0 2.4n\nc1 x 0 1p\nb1 x 0 i='-20m*v(x)+5m*v(x)*v(x)*v(x)'\nikick 0 x pulse(0 1p 0 1p 1p 10p 1)\n", 1e8, (5, 20), True),
    ("a weak oscillator that grows from 1e-10 V", NMOS + STAGE + "vin i 0 sin(0.5 0.1 100meg)\nl1 x 0 2.4n\nc1 x 0 1p\nb1 x 0 i='-0.2m*v(x)+0.05m*v(x)*v(x)*v(x)'\nikick 0 x pulse(0 10p 0 1p 1p 10p 1)\n", 1e8, (5, 20, 60), True),
    ("self-heating: a thermal node of 1,000 periods", NMOS + STAGE + "vin i 0 sin(0.5 0.1 100meg)\nb1 0 t i='v(d)*(1.1-v(d))*2e-4'\nrt t 0 1k\nct t 0 10n\nb2 v d i='1u*v(t)*1000'\n", 1e8, (5, 20), True),
]


def main():
    for name, deck, tone, counts, repeats in CASES:
        period, turns = 1 / tone, None
        for count in counts:
            turns = rules.corners(deck, count * period)
            names, rows = rules.transient(sys.argv[1], deck, period / 200, count * period)
            grid = np.arange(200 * count + 1) * period / 200
            table = rules.curve(rows[:, 0], rows, grid, turns, True)[:, list(names.values())]
            moved, stopped = [], count
            for p in range(1, count):
                within = table[200 * (p - 1):200 * p + 1]
                move = abs(within[-1] - within[0]) / (1e-3 * (within.max(axis=0) - within.min(axis=0)) + 1e-6)
                moved.append(move.max())
                growth = min(max(1, moved[-1] / moved[-2]), 1e3) if p > 1 and moved[-2] > 0 else 1
                if moved[-1] * (count - p) * growth ** (count - p) <= 0.01:
                    stopped = p
                    break
            offs = []
            for rule in ("lines, 200", "bend, integral"):
                full = rules.harmonics(rows, period, rule, turns)[:, list(names.values())]
                end = stopped * period
                cut = rows[rows[:, 0] < end * (1 - 1e-9)]
                cut = np.concatenate([cut, rules.curve(rows[:, 0], rows, np.array([end]), turns if "bend" in rule else None, "bend" in rule)])
                cut[-1, 0] = end
                found = rules.harmonics(cut, period, rule, turns)[:, list(names.values())]
                big = np.maximum(abs(full[1:]).max(axis=0), abs(found[1:]).max(axis=0))
                off = np.sqrt((abs(full - found) ** 2).sum(axis=0)) / np.maximum(big, 5e-4)
                worst = off.argmax()
                offs.append(f"{off[worst]:.1e} at {list(names)[worst]}")
            truth = ""
            if stopped < count and count <= 20:
                fine_names, fine = rules.transient(sys.argv[1], deck, period / 3200, count * period, rules.CAREFUL)
                exact = rules.harmonics(fine, period, "cubic, integral", turns)[:, [fine_names[one] for one in names]]
                far = [(np.sqrt((abs(one - exact) ** 2).sum(axis=0)) / np.maximum(abs(exact[1:]).max(axis=0), 5e-4)).max() for one in (full, found)]
                truth = f"; from the careful run the full one is {far[0]:.1e} off, the stopped one {far[1]:.1e}"
            print(f"{name:52} {count:4} periods, stops at {stopped:4}  sources {'repeat' if repeats else 'do NOT repeat: never stopped'}; off {offs[0]}, by the bend {offs[1]}; last move {moved[-1]:.1e}{truth}", flush=True)


def places():
    for name in ("amplifier 10", "amplifier 1000", "ring mixer", "Gilbert cell", "corpus diode_clipper", "amplifier of 20, 40 wires each"):
        _, _, deck, tone, _ = next(case for case in rules.decks.every() if case[0].startswith(name))
        period = 1 / rules.number(tone)
        turns = rules.corners(deck, 5 * period)
        for steps in (200, 187.3, 61.7):
            names, rows = rules.transient(sys.argv[1], deck, period / steps, 5 * period)
            inside = rows[(rows[:, 0] >= period) & (rows[:, 0] <= 2 * period)][:, list(names.values())]
            size = 1e-3 * (inside.max(axis=0) - inside.min(axis=0)) + 1e-6
            told = []
            for how in ("line", "bend", "cubic"):
                at = rules.curve(rows[:, 0], rows, np.arange(6) * period, None if how == "line" else turns, how == "bend")[:, list(names.values())]
                told.append(f"{how} {(abs(at[2] - at[1]) / size).max():.1e}")
            print(f"{name:32} {steps:6} steps a period: {'; '.join(told)}", flush=True)


if __name__ == "__main__":
    places() if "places" in sys.argv else main()
