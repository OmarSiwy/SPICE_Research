#!/usr/bin/env python3
"""The line of DECISIONS P15: is a period told where its own transient does not keep it, and only there, at what cost, and with the bytes it had?

Usage: python3 -I kept.py <circuit-spice with every model> <the same without the check, or -> [<part of a deck's name>]
A line an answer: how far the furthest mean or first harmonic of a column is off over its swing, what was said, the instructions of the check over those of the
analysis itself (without the deck's reading), and whether the numbers are the same bytes. Over a hundredth off must be told, under a thousandth must not. Ends
with the number of answers that break this or have other bytes. The cost needs `perf` and the second program.

Truth: `.pss` of 4,096 steps, which a `.tran` of many periods must agree with to a thousandth, or the deck is an error. An oscillator is kicked by a current
there and is compared by the size of its first harmonic. What the check does not see is a node slower than many periods: it keeps the start it was given."""
import concurrent.futures
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import judges  # noqa: E402
from waves import MOS, Nothing, compare, run, shape  # noqa: E402

CORPUS = os.environ.get("CORPUS", "/home/omare/Documents/Projects/Ongoing/spice-work/conformance/tests/netlist") + "/hb/*.sp"
B4 = MOS.replace("u0=300", "u0=300 k1=0.5")


def switch(farads):
    return MOS + f"vdd in 0 0.4\nvck ck 0 pulse(0 1.2 0 1n 1n 48n 100n)\nm1 in ck x 0 n w=2u l=0.1u\nc1 x 0 {farads}\ni1 x 0 200n\nr1 x 0 10meg\n"


def conductance(farads):
    return f"i1 0 x {farads * 1e6:g}\nr1 x 0 {1e-6 / farads:g}\nc1 x 0 {farads:g}\nb1 x 0 i='v(x)*1m*max(0,v(lo))'\nvl lo 0 sin(0 1 1meg)\n"


# Name, deck, frequency (and an oscillator's node), periods until a transient has settled, harmonics asked.
DECKS = [(f"BSIM4 switch on {farads}", switch(farads), "10meg", 20, (8, 32, 64)) for farads in ("20f", "100f", "1p")] + [
    ("1 fF through 1 mS", conductance(1e-15), "1meg", 20, (8, 32, 64)),
    ("1 pF through 1 mS", conductance(1e-12), "1meg", 20, (8, 32)),
    ("clocked pair", B4 + judges.PAIR, "100meg", 40, (8, 32)),
    ("ring mixer", judges.RING.replace("vs s1 0 0", "vs s1 0 0.1"), "100meg", 60, (8, 32)),
    ("switched capacitor", judges.PUMPED[2][1].replace("vs s 0 ac 1", "vs s 0 0.5") + judges.CLOCK, "1meg", 400, (8, 32)),
    ("rectifier, slow output", "v1 a 0 sin(0 5 1k)\nd1 a o d\n.model d d is=1e-14 rs=1 cjo=2p\nc1 o 0 100u\nr1 o 0 10k\n", "1k", 12000, (8, 32, 64)),
    ("linear", "v1 a 0 sin(1 1 1k)\nr1 a b 1k\nc1 b 0 100n\nl1 b c 10m\nr2 c 0 2k\n", "1k", 60, (8, 32)),
    ("linear, 5 ns of 1 us", "v1 a 0 pulse(0 1 100n 1n 1n 3n 1u)\nr1 a b 1k\nc1 b 0 100p\n", "1meg", 40, (8, 32, 64)),
    ("linear, half of 1 us, RC of 10 us", "v1 a 0 pulse(0 1 100n 1n 1n 500n 1u)\nr1 a b 10k\nc1 b 0 1n\n", "1meg", 200, (8, 32, 64)),
    ("linear, ringing at Q 10", "v1 a 0 pulse(0 1 0 1n 1n 49n 100n)\nr1 a b 10\nl1 b c 1u\nc1 c 0 100p\n", "10meg", 200, (8, 32, 64)),
    ("Gilbert cell", judges.cell(), "100meg", 40, (8, 32)),
    ("LC oscillator", "l1 x 0 1u\nc1 x 0 1n\nb1 x 0 i='-4m*v(x)+1m*v(x)*v(x)*v(x)'\n.ic v(x)=0.5\n", "v(x) 5meg", 200, (8, 32)),
]
for path in sorted(glob.glob(CORPUS)):
    lines = open(path).read().split("\n")[1:]
    card = [line.split() for line in lines if line.lower().startswith(".hb ")]
    # One tone, no sweep and no subharmonics: what circuit-spice reads.
    if len(card) == 1 and not {"sweep", "subharms"} & set(card[0]) and (len(card[0]) == 3 or card[0][1].startswith("v(")):
        body = "\n".join(line for line in lines if line.strip() and not line.lower().startswith((".hb ", ".end", "*"))) + "\n"
        DECKS.append(("corpus " + os.path.basename(path)[:-3], body, " ".join(card[0][1:-1]), 200, (int(card[0][-1]),)))


def counted(program, deck, cards):
    """The instructions of a run, and the bytes it wrote."""
    perf = shutil.which("perf") or max(glob.glob("/nix/store/*/bin/perf"), key=os.path.getmtime)
    with tempfile.TemporaryDirectory() as folder:
        with open(f"{folder}/d.cir", "w") as file:
            file.write(f"trial\n{deck}{cards}\n.end\n")
        subprocess.run([perf, "stat", "-x,", "-e", "instructions:u", "-o", f"{folder}/count", program, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, timeout=1800)
        count = int(next(line for line in open(f"{folder}/count") if "instructions" in line).split(",")[0])
        return count, open(f"{folder}/o.raw", "rb").read() if os.path.exists(f"{folder}/o.raw") else b""


def judge(case):
    name, deck, hertz, periods, harmonics = case
    free, tone = hertz.startswith("v("), float(hertz.split()[-1].replace("meg", "e6").replace("k", "e3"))
    # An oscillator's phase is where it was pinned.
    turned = (lambda shapes: {key: (mean, abs(first), *rest) for key, (mean, first, *rest) in shapes.items()}) if free else (lambda shapes: shapes)
    fine = [plot for plot in run(deck, f".pss {hertz} 4096")[0] if "Steady" in plot[0]]
    if not fine:
        raise Nothing(f"{name}: no .pss of 4096 steps")
    period = fine[0][2][-1, 0].real if free else 1 / tone
    truth = turned(shape(fine[0], period))
    kicked = re.sub(r"(?m)^\.ic.*\n", "", deck) + f"ikick 0 {hertz.split()[0][2:-1]} pulse(0 1m 0 {period / 1000:g} {period / 1000:g} {period / 5:g} 1)\n" if free else deck
    kept, end = 3 if free else 1, periods / tone
    long = [plot for plot in run(kicked, f".tran {period / 2000:g} {end:g} {end - kept / tone:g} {period / 2000:g}")[0] if "ransient" in plot[0]]
    off, where, columns = compare(turned(shape(long[0], period)), truth) if long else (9, "no .tran", 0)
    # Behind a slow output the swing is a thousandth of the level, and reltol is of the level.
    level = max(value[3] / value[2] for value in truth.values() if value[2] > 1e-6)
    if off > 1e-3 * max(1, level):
        raise Nothing(f"{name}: .tran and .pss 4096 are {off:.1e} apart at {where}")
    lines, broken, costs = [], 0, []
    empty = counted(sys.argv[2], deck, ".op")[0] if sys.argv[2] != "-" else 0
    for card, label in [(f".hb {hertz} {count}", f".hb {count}") for count in harmonics] + [(f".pss {hertz} {count}", f".pss {count}") for count in (64, 256)]:
        plots, text = run(deck, card)
        found = [plot for plot in plots if "Harmonic" in plot[0] or "Steady" in plot[0]]
        if "NOT COMPLETE" in text or not found:
            lines.append(f"{name:36} {label:9} not complete, and says so")
            broken += "NOT COMPLETE" not in text
            continue
        _, columns, rows = found[0]
        if ".hb" in card:
            shapes = {column: (rows[0, index].real, rows[1, index], 0, 0) for index, column in enumerate(columns) if index}
        else:
            shapes = shape(found[0], rows[-1, 0].real)
        off, where, _ = compare(turned(shapes), truth)
        told = re.findall(r"not kept: (.*?) is off by ([0-9.]+)%", text)
        wrong = off > 1e-2 and not told or off < 1e-3 and bool(told)
        line = f"{name:36} {label:9} {'BROKEN' if wrong else 'ok    '} off {off:.1e} {where:14} {'told ' + ' '.join(told[0]) + '%' if told else 'silent':22}"
        if empty:
            (with_check, bytes_with), (without, bytes_without) = (counted(program, deck, card) for program in sys.argv[1:3])
            costs.append((card.split()[0], (with_check - without) / max(without - empty, 1), f"{name}, {label}"))
            same = bytes_with == bytes_without and len(bytes_with) > 300
            line += f" costs {costs[-1][1]:.2f}{'' if same else ' OTHER BYTES'}"
            wrong = wrong or not same
        broken += wrong
        lines.append(line)
    return "\n".join(lines), broken, costs


if __name__ == "__main__":
    chosen = [deck for deck in DECKS if len(sys.argv) < 4 or sys.argv[3] in deck[0]]
    with concurrent.futures.ThreadPoolExecutor(5) as pool:
        told = list(pool.map(judge, chosen))
    print("\n".join(text for text, _, _ in told))
    for kind in (".hb", ".pss"):
        costs = sorted((cost, where) for _, _, all_costs in told for card, cost, where in all_costs if card == kind)
        if costs:
            print(f"the check over the {kind} itself: {costs[len(costs) // 2][0]:.3f} on the median of {len(costs)}, {costs[-1][0]:.2f} at most ({costs[-1][1]})")
    sys.exit(int(sum(broken for _, broken, _ in told)) if told else "no deck has that in its name")
