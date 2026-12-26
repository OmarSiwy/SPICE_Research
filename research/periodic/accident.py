#!/usr/bin/env python3
"""Small signals about a period that two numbers of harmonics may agree on and both have wrong: a node that is sampled fast and then held, and a clock whose
pulse stands between the samples of both.

Usage: python3 -I accident.py <circuit-spice with every model> [fixed]
One block a deck: the truth, its own doubt, how far `.pac` is off over the largest true slope, and what it says. With `fixed` also `.hbac` behind 16, 32 and 64
harmonics. Ends with the number of decks off by over a hundredth without a word.

The truth has no harmonics and no small signal in it: the slope of each node's mean and first harmonic over the DC level of the source, from two `.pss` of 4,096
steps a millivolt apart. A signal of 1 kHz is that slope where every node forgets within a period, as here. Its doubt is the same from 2,048 steps; the deck with
edges of 0.2 ns has one of 5e-2 and says no more than that.
Tried on settled-harmonics 43cb2ba5: eleven of twelve told or within a hundredth; the pulse between the samples silent, 0.00006 for 0.968. A period that is
run once more in time (DECISIONS P15) tells that one."""
import concurrent.futures
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from waves import MOS, Nothing, run, says, shape  # noqa: E402


def hold(farads, width, edge):
    return MOS + f"vck ck 0 pulse(0 1.2 0 {edge}n {edge}n {width}n 100n)\nm1 in ck x 0 n w=2u l=0.1u\nc1 x 0 {farads}\ni1 x 0 200n\nr1 x 0 10meg\n"


def conductance(farads):
    return f"c1 x 0 {farads:g}\nr1 x in {1e-6 / farads:g}\nb1 x 0 i='v(x)*1m*max(0,v(lo))'\ni1 0 x {farads * 1e6:g}\nvl lo 0 sin(0 1 1meg)\n"


# 65 and 129 samples of 1 us have none between 100.8 and 107.7 ns.
BETWEEN = MOS + "vck ck 0 pulse(0 1.2 101.5n 0.5n 0.5n 3n 1u)\nm1 in ck x 0 n w=2u l=0.1u\nc1 x 0 100f\nr1 x 0 100meg\n"
DECKS = [("BSIM4 hold of 100f, open for 4 ns between the samples of 1 us", BETWEEN, 1e6)]
DECKS += [(f"BSIM4 hold of {farads}, open for {width} of 100 ns, edges of {edge} ns", hold(farads, width, edge), 1e7) for farads, width, edge in
          (("20f", 48, 1), ("100f", 48, 1), ("20f", 20, 1), ("20f", 48, 5), ("20f", 48, 0.2), ("5f", 48, 1), ("20f", 3, 0.5), ("1p", 48, 1))]
DECKS += [(f"{farads:g} F through 1 mS", conductance(farads), 1e6) for farads in (1e-15, 3e-14, 1e-12)]


def slopes(deck, hertz, steps):
    shapes = []
    for moved in (-5e-4, 5e-4):
        plots, text = run(deck + f"vin in 0 {0.4 + moved:.6f}\n", f".pss {hertz:g} {steps}")
        if not plots or "NOT COMPLETE" in text:
            raise Nothing("no .pss: " + text[-120:])
        shapes.append(shape(plots[-1], 1 / hertz))
    low, high = shapes
    return {name: ((high[name][0] - low[name][0]) / 1e-3, (high[name][1] - low[name][1]) / 1e-3) for name in low if name == "v(x)"}


def judge(case):
    name, deck, hertz = case
    truth, coarse = slopes(deck, hertz, 4096), slopes(deck, hertz, 2048)
    largest = max(abs(value) for pair in truth.values() for value in pair)
    doubt = max(abs(a - b) for node in truth for a, b in zip(truth[node], coarse[node])) / largest
    lines, silent = [f"{name}: the slope of the mean is {truth['v(x)'][0]:.5f}, its doubt {doubt:.1e}"], 0
    cards = [("itself", f".pac {hertz:g} lin 1 1k 1k 3")]
    if "fixed" in sys.argv[2:]:
        cards += [(str(count), f".hb {hertz:g} {count}\n.hbac lin 1 1k 1k") for count in (16, 32, 64)]
    for label, card in cards:
        plots, text = run(deck + "vin in 0 0.4 ac 1\n", card)
        found = [dict(zip(columns, rows[0])) for _, columns, rows in plots if "v(x)_h0" in columns]
        said = says(text)
        if not found:
            lines.append(f"   {label:7} no answer: {said}")
            silent += not said
            continue
        off = max(abs(found[0]["v(x)_h0"] - truth["v(x)"][0]), abs(2 * found[0]["v(x)_h1"] - truth["v(x)"][1])) / largest
        silent += label == "itself" and off > max(1e-2, doubt) and not said
        lines.append(f"   {label:7} {found[0]['v(x)_h0'].real:.5f}, off {off:.1e}, says {said or 'nothing'}")
    return "\n".join(lines), silent


if __name__ == "__main__":
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        told = list(pool.map(judge, DECKS))
    print("\n".join(text for text, _ in told))
    sys.exit(int(sum(silent for _, silent in told)))
