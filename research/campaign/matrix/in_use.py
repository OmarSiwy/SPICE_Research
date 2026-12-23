#!/usr/bin/env python3
"""The two small layouts as they are used on the chip, beside the old decks in which every input toggles all the time.

    python3 -I in_use.py [digital_pll_use] [caravel_clocking_use]     needs cases/<layout>.txt (designs.py) and the testbed
    python3 -I in_use.py --table                                      what each input does, and how we know

Writes cases/<name>.txt and the start cases/<name>.ngspice (one row; stock.py then adds ngspice's run). The same wires, cells,
supply and transistor cards as the old deck, which are the testbed's and not sky130's: a ring of them does not run at the
frequency the sources give. Sources: efabless/caravel at the commit the layouts come from (testbed/sky130.py), its RTL,
constraints and pll test; docs/other/digital_locked_loop.txt. Read as data, nothing of it is run.
"""
import json
import os
import subprocess
import sys

import numpy as np

import settle

DATA = settle.DATA
HIGH = 1.2
# The ports in the order of the wire file's *P lines, which is that of in0, in1, ... in the decks.
TRIM = [0, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 1, 20, 21, 22, 23, 24, 25, 2, 3, 4, 5, 6, 7, 8, 9]
PLL = ["dco", *(f"div[{k}]" for k in range(5)), "enable", *(f"ext_trim[{k}]" for k in TRIM), "osc", "resetb"]
CLOCKING = ["ext_clk", "ext_clk_sel", "ext_reset", "pll_clk", "pll_clk90", "porb", "resetb", "sel2[0]", "sel2[1]", "sel2[2]", "sel[0]", "sel[1]", "sel[2]"]
DIVIDE, OUT = 9, 2                      # feedback divider; both output dividers
CLOCK, EDGE = 20e-9 / 3, 150e-12        # the pll's clock at the constraint file's 150 MHz, and its transition time


def edge_at(when, rise=EDGE):           # one rising edge of the board's 10 MHz clock
    return (0.0, HIGH, when, rise, rise, 50e-9 - rise, 100e-9)


def clock(delay, period, edge):
    return (0.0, HIGH, delay, edge, edge, period / 2 - edge, period)


# name: (layout, ports, length, sources in the deck, sources while it settles, length of that, notes)
def digital_pll_use():
    level = {"dco": 0, "enable": 1, "resetb": 1, **{f"div[{k}]": DIVIDE >> k & 1 for k in range(5)}, **{f"ext_trim[{k}]": int(k != 12) for k in range(26)}}
    length = 10e-9
    return "digital_pll", PLL, length, {**level, "osc": edge_at(length / 2)}, {**level, "osc": 0, "enable": (0.0, HIGH, 1e-9, EDGE, EDGE, 1.0, 2.0)}, 6e-9


def caravel_clocking_use():
    level = {"ext_clk_sel": 0, "ext_reset": 0, "porb": 1, "resetb": 1, **{f"{s}[{k}]": OUT >> k & 1 for s in ("sel", "sel2") for k in range(3)}}
    length, quick = 2 * CLOCK, CLOCK / 4                      # settled on a clock four times as fast: only the state counts
    first = 0.5e-9
    deck = {**level, "ext_clk": edge_at(length / 2), "pll_clk": clock(first, CLOCK, EDGE), "pll_clk90": clock(first + CLOCK / 4, CLOCK, EDGE)}
    start = {**level, "ext_clk": 0, "resetb": (0.0, HIGH, 1e-9, EDGE, EDGE, 1.0, 2.0), "pll_clk": clock(quick, quick, 100e-12), "pll_clk90": clock(1.25 * quick, quick, 100e-12)}
    return "caravel_clocking", CLOCKING, length, deck, start, 13 * quick     # both clocks low, twelve periods after the reset


WHY = {
    "digital_pll_use": [
        ("resetb, enable", "high; reset once, before the deck begins", "known: the RTL (either low holds the ring); pll test"),
        ("dco", "low: the loop closed, not free-running", "known to be a mode in use: the pll test sets enable = 1, dco = 0. After power-up it is 1 with enable 0"),
        ("div[4:0]", f"{DIVIDE}", "known: the documentation's example, 10 MHz times 9; the register's default is 4"),
        ("ext_trim[25:0]", "all ones but bit 12", "known: the register's default; not used by the ring while dco is low"),
        ("osc", "10 MHz, one rising edge in the middle", "frequency known: the board's oscillator. Edge in the window: guess; 10 ns hold one in only one of five"),
        ("start", "the ring running freely from reset, trim at its fastest", "guess: a locked loop would have some trim bits set and a slower ring"),
        ("length", "10 ns, steps of at most 10 ps as in the old deck", "guess"),
    ],
    "caravel_clocking_use": [
        ("porb, resetb, ext_reset", "high, high, low; reset once, before the deck begins", "known: the RTL and its comments"),
        ("ext_clk_sel", "low: the pll's clock in use", "known mode; after power-up it is high (bypass)"),
        ("pll_clk, pll_clk90", "150 MHz, a quarter period apart, edges of 150 ps", "known: constraints and RTL; the quarter's sign: guess"),
        ("sel, sel2", f"{OUT}: divide by two", "known: the registers' defaults"),
        ("ext_clk", "10 MHz, one rising edge in the middle", "as osc above"),
        ("length", "two periods of the pll's clock", "guess"),
    ]}


def text(base, ports, sources, length, step):
    lines = []
    for line in open(os.path.join(DATA, "cases", base + ".txt")):
        w = line.split()
        if w and w[0] == "vpulse":
            s = sources[ports[int(w[1][2:])]]
            line = f"vdc {w[1]} 0 {HIGH * s!r}\n" if isinstance(s, int) else f"vpulse {w[1]} 0 " + " ".join(repr(float(f"{v:.9g}")) for v in s) + "\n"
        elif w and w[0] == "tran":
            line = f"tran {step!r} {float(f'{length:.9g}')!r}\n"
        lines.append(line)
    return lines


def make(name):
    base, ports, length, deck, start, settled = globals()[name]()
    if len(ports) != sum(line.startswith("vpulse") for line in open(os.path.join(DATA, "cases", base + ".txt"))):
        raise SystemExit(f"{base}: another number of ports")
    path = os.path.join(DATA, "cases", name)
    open(path + ".txt", "w").writelines(text(base, ports, deck, length, 1e-11))
    trial = path + "_settle"
    lines = text(base, ports, start, settled, 1e-11)
    open(trial + ".txt", "w").writelines(lines)
    names = [w[1] for w in map(str.split, lines) if w[0] == "node"]
    first = np.zeros(len(names) + 1)
    for w in map(str.split, lines):
        if w[0] == "vdc":
            first[1 + names.index(w[1])] = float(w[3])
    settle.table(trial + ".ngspice", first[None, :])
    order = os.path.join(os.path.dirname(os.path.abspath(__file__)), "orders", base + ".metis.order")
    run = subprocess.run([os.path.join(DATA, "testbed-build", "testbed"), "tran", name + "_settle", "ideas=mx-incomplete", "ratio=1e9", "shelf=40", "same_a=1.1", f"order={order}", f"data={DATA}", "scale=10", f"waveform={trial}.wave"],
                         capture_output=True, text=True)
    if run.returncode:
        raise SystemExit(run.stderr[-800:])
    counts = json.loads(run.stdout)["counts"]
    with open(trial + ".wave", "rb") as file:
        points, columns = np.fromfile(file, np.int64, 2)
        x = np.fromfile(file, np.float64).reshape(points, columns + 1)
    last = x[-1].copy()
    last[0] = 0
    settle.table(path + ".ngspice", last[None, :])
    if "--keep" not in sys.argv:
        os.remove(trial + ".wave")
    print(name, {k: counts[k] for k in ("steps", "rejected", "iterations")}, flush=True)


if __name__ == "__main__":
    if "--table" in sys.argv:
        for name, rows in WHY.items():
            print(name + "\n" + "\n".join(f"  {a}: {b}  [{c}]" for a, b, c in rows))
    else:
        for name in [a for a in sys.argv[1:] if not a.startswith("-")] or list(WHY):
            make(name)
