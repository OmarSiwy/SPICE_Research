#!/usr/bin/env python3
"""The small signals and the noise about a period, `.pac`, `.hbac`, `.pnoise` and `.hbnoise`, against judges that are none of ours to bend: arithmetic
by hand and in numpy, transients, `.ac` and `.noise`, and an ideal source. Written by one who had not written the analyses.
Whoever touches `src/analysis/periodic` runs it before an offer; the gate does not.

Usage: python3 -I judges.py <circuit-spice with every model> [<part of a judge's name>...]
Every deck runs at the options it has without a word, on one thread. One line a case; ends with 1 where one is over its line (`LINES`) or does not
complete. Needs numpy. All of it takes some four minutes; the pairs alone most of that.

- `closed`: 1 V through 1 kohm into 1 mS (1 + 0.8 sin wt): v = 1 / (2 + 0.8 sin wt). `sprack`'s deck.
- `pumped`: conductances pumped by a clock, two and three nodes and a switched capacitor, 1 kHz to 10.3 times the clock, sidebands -3 to 3 and the
  noise, against (j (w + k w0) C + G0) X_k + sum of G_(k-m) X_m = source, cut at 150 harmonics.
- `gilbert`: a BSIM4 Gilbert cell, 21 sidebands at three tones, against a transient with a tone of 0.25 mV less the one without it. The rest falls with the square of the tone.
- `still`: the same cell under a clock of a microvolt, against `.ac`, and against `.noise` without flicker, which `.pnoise` leaves out by design.
- `sixteen`: 16 harmonics against 32.
- `pairs`: the noise of v(a,b) against that of an ideal E across a and b, in one deck, so of one orbit: BSIM4 and MOS1 pairs with a clocked tail, a diode ring.
- `held`: open faults, printed and not counted: `.hb` and `.pss` where a node is sampled fast and held, against `.tran`.
"""
import concurrent.futures
import math
import os
import subprocess
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "frontend"))
from corpus import plots_of  # noqa: E402

LINES = {"closed": 1e-12, "pumped": 1e-9, "gilbert": 5e-5, "still": 1e-6, "sixteen": 1e-5, "pairs": 1e-6}
CLOCK = "vl lo 0 sin(0 1 1meg)\nrl lo 0 1k\n"
FOUR_KT = 4 * 1.380649e-23 * 300.15


def run(deck, cards):
    """The plots of a deck with a point: name, columns, rows; and what was said where it did not complete."""
    with tempfile.TemporaryDirectory() as folder:
        with open(f"{folder}/d.cir", "w") as file:
            file.write(f"judge\n{deck}{cards}\n.end\n")
        told = subprocess.run([sys.argv[1], f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True, timeout=900)
        plots = plots_of(open(f"{folder}/o.raw", "rb").read()) if os.path.exists(f"{folder}/o.raw") else []
    said = " ".join(line.strip() for line in (told.stdout + told.stderr).split("\n") if "NOT COMPLETE" in line or "refused" in line)
    return [(name, columns, [[rows.at(row, column) for column in range(len(columns))] for row in range(len(rows))]) for name, columns, rows in plots if len(rows)], said


def sidebands(deck, card):
    plots, said = run(deck, card)
    found = [plot for plot in plots if any("_h" in column for column in plot[1])]
    if said or not found:
        raise ValueError(said or "no sidebands")
    return [dict(zip(found[0][1], row)) for row in found[0][2]]


def density(deck, cards):
    """The noise of the output at every frequency of the one noise plot among the plots."""
    plots, said = run(deck, cards)
    if said:
        raise ValueError(said)
    (columns, rows), = [(columns, rows) for _, columns, rows in plots if "onoise_spectrum" in columns]
    return [abs(row[columns.index("onoise_spectrum")]) for row in rows]


def closed():
    hand = {k: np.mean(np.exp(-2j * np.pi * k * np.arange(4096) / 4096) / (2 + 0.8 * np.sin(2 * np.pi * np.arange(4096) / 4096))) for k in range(-3, 4)}
    for card in (".pac 1meg lin 1 1k 1k 3", ".hb 1meg 32\n.hbac lin 1 1k 1k"):
        got = sidebands("vs s 0 ac 1\nr1 s x 1k\nb1 x 0 i='v(x)*1m*(1+0.8*v(lo))'\n" + CLOCK, card)[0]
        yield card.split("\n")[-1][:6], max(abs(got[f"v(x)_h{k}"] - hand[k]) for k in hand)


def harmonic_system(farads, siemens, pumps, hertz, cut=150):
    """The matrix of the harmonics -cut to cut of every node: `pumps` are conductances of the clock's angle between two nodes, -1 for ground."""
    size, count, steps = 2 * cut + 1, len(farads), np.arange(-cut, cut + 1)
    matrix = np.zeros((count * size, count * size), complex)
    block = lambda i, j: (slice(i * size, (i + 1) * size), slice(j * size, (j + 1) * size))
    for i in range(count):
        matrix[block(i, i)] += np.diag(siemens[i] + 2j * np.pi * (hertz + steps * 1e6) * farads[i])
    for a, b, conductance in pumps:
        spectrum = np.fft.fft(conductance(2 * np.pi * np.arange(4096) / 4096)) / 4096
        between = spectrum[(steps[:, None] - steps[None, :]) % 4096]
        for i, j, sign in ((a, a, 1), (b, b, 1), (a, b, -1), (b, a, -1)):
            if i >= 0 and j >= 0:
                matrix[block(i, j)] += sign * between
    return matrix, size, cut


def closing(sign):
    return lambda angle: 1e-3 * (1 + np.tanh(4 * sign * np.sin(angle))) / 2 + 1e-9


# Name, deck, nodes, farads and siemens to ground a node, pumps, source into the first node, its resistors by (node, ohms).
PUMPED = [
    ("two nodes", "vs s 0 ac 1\nr1 s x 1k\nc1 x 0 100p\nb1 x 0 i='v(x)*(1m+0.8m*v(lo))'\n", "x", [1e-10], [1e-3],
     [(0, -1, lambda t: 1e-3 + 0.8e-3 * np.sin(t))], 1e-3, [(0, 1e3)]),
    ("three nodes", "vs s 0 ac 1\nr1 s x 1k\nc1 x 0 100p\nb1 x y i='(v(x)-v(y))*(1m+0.9m*v(lo))'\nc2 y 0 50p\nr2 y 0 2k\nb2 y 0 i='v(y)*(0.5m+0.4m*v(lq))'\n"
     "vq lq 0 sin(0 1 1meg 0 0 90)\nrq lq 0 1k\n", "xy", [1e-10, 5e-11], [1e-3, 5e-4],
     [(0, 1, lambda t: 1e-3 + 0.9e-3 * np.sin(t)), (1, -1, lambda t: 0.5e-3 + 0.4e-3 * np.cos(t))], 1e-3, [(0, 1e3), (1, 2e3)]),
    ("switched capacitor", "vs s 0 ac 1\nr1 s i 50\nc0 i 0 1p\nb1 i x i='(v(i)-v(x))*(1m*(1+tanh(4*v(lo)))/2+1n)'\nc1 x 0 20p\n"
     "b2 x y i='(v(x)-v(y))*(1m*(1+tanh(-4*v(lo)))/2+1n)'\nc2 y 0 100p\nr2 y 0 1meg\n", "ixy", [1e-12, 2e-11, 1e-10], [0.02, 0, 1e-6],
     [(0, 1, closing(1)), (1, 2, closing(-1))], 0.02, [(0, 50), (2, 1e6)]),
]


def pumped():
    for name, deck, nodes, farads, siemens, pumps, source, resistors in PUMPED:
        for hertz in (1e3, 5e5, 9.99e5, 1.03e7):
            matrix, size, cut = harmonic_system(farads, siemens, pumps, hertz)
            unit = lambda node: np.eye(1, len(matrix), node * size + cut)[0]
            volts, adjoint = np.linalg.solve(matrix, source * unit(0)), np.linalg.solve(matrix.T, unit(len(nodes) - 1))
            noise = math.sqrt(sum(FOUR_KT / ohms * np.sum(np.abs(adjoint[node * size:(node + 1) * size]) ** 2) for node, ohms in resistors))
            for orbit, small, about in (("", "pac 1meg", " 1meg"), (".hb 1meg 32\n", "hbac", "")):
                got = sidebands(deck + CLOCK, f"{orbit}.{small} lin 1 {hertz:g} {hertz:g}" + (" 3" if about else ""))[0]
                worst = 0
                for at, node in enumerate(nodes):
                    due = {k: volts[at * size + cut + k] for k in range(-3, 4)}
                    worst = max(worst, max(abs(got[f"v({node})_h{k}"] - due[k]) for k in due) / max(map(abs, due.values())))
                yield f"{name}, {small[:4]} at {hertz:g} Hz", worst
                card = f"{orbit}.{small[0] if about else 'hb'}noise v({nodes[-1]}) vs lin 1 {hertz:g} {hertz:g}{about}"
                yield f"{name}, noise at {hertz:g} Hz", abs(density(deck + CLOCK, card)[0] / noise - 1)


def cell(volts="0.25", rf="0.7 ac 1", quiet=""):
    """A Gilbert cell: the tone at one side of the lower pair, the clock at the four above, unequal loads."""
    return (f".model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=300 k1=0.5{quiet}\nvdd vdd 0 1.8\nvrf s 0 {rf}\nrs s rp 200\nvrn rn 0 0.7\n"
            f"vlp lp 0 sin(1.2 {volts} 100meg)\nvln ln 0 sin(1.2 {volts} 100meg 0 0 180)\nmt t bias 0 0 n w=8u l=0.2u\nvb bias 0 0.6\n"
            "m1 a rp t 0 n w=6u l=0.1u\nm2 b rn t 0 n w=6u l=0.1u\nm3 op lp a 0 n w=5u l=0.1u\nm4 on ln a 0 n w=5u l=0.1u\nm5 op ln b 0 n w=5u l=0.1u\nm6 on lp b 0 n w=5u l=0.1u\n"
            "r1 vdd op 2k\nr2 vdd on 2.2k\nc1 op 0 60f\nc2 on 0 50f\nca a 0 5f\ncb b 0 5f\n")


def gilbert():
    volts = 0.25e-3
    for hertz in (110e6, 75e6, 310e6):
        period = 1 / math.gcd(int(hertz), 100_000_000)
        grid, waves = np.linspace(3 * period, 4 * period, 64001), []
        for size in (volts, 0):
            plots, said = run(".option reltol=1e-6 vntol=1e-9 abstol=1e-15\n" + cell(rf=f"sin(0.7 {size:g} {hertz:g})"), f".tran {period / 2000:g} {4 * period:g} 0 {period / 16000:g}")
            if said:
                raise ValueError(said)
            _, columns, rows = plots[0]
            time = np.array([row[columns.index("time")].real for row in rows])
            waves.append({node: np.interp(grid, time, [row[columns.index(node)].real for row in rows]) for node in ("v(op)", "v(on)", "v(a)")})
        due = {(node, k): 2j * np.trapezoid((waves[0][node] - waves[1][node]) * np.exp(-2j * np.pi * (hertz + k * 1e8) * (grid - 3 * period)), grid) / period / volts
               for node in waves[0] for k in range(-3, 4)}  # j: the tone is a sine
        for card in (f".pac 100meg lin 1 {hertz:g} {hertz:g} 3", f".hb 100meg 32\n.hbac lin 1 {hertz:g} {hertz:g}"):
            got = sidebands(cell(), card)[0]
            yield f"tone of {hertz:g} Hz, gain down {abs(got['v(op)_h-1']):.6f}", max(abs(got[f"{node}_h{k}"] - want) for (node, k), want in due.items()) / max(map(abs, due.values()))


def still():
    deck, sweep = cell(volts="1e-6", quiet=" noia=0 noib=0 noic=0"), "dec 2 1meg 10g"
    ac = run(deck, f".ac {sweep}")[0][0]
    noise = density(deck, f".noise v(op,on) vrf {sweep}")
    for orbit, small, white in (("", f".pac 100meg {sweep} 1", f".pnoise v(op,on) vrf {sweep} 100meg"), (".hb 100meg 32\n", f".hbac {sweep}", f".hbnoise v(op,on) vrf {sweep}")):
        worst = 0
        for row, got in zip(ac[2], sidebands(deck, orbit + small)):
            due = {column: value for column, value in zip(ac[1], row) if column.startswith("v(")}
            worst = max(worst, max(abs(got[column + "_h0"] - value) for column, value in due.items()) / max(map(abs, due.values())))
        yield f"{small[1:5]} against .ac", worst
        yield f"{white[1:8]} against .noise", max(abs(b / a - 1) for a, b in zip(noise, density(deck, orbit + white)))


def sixteen():
    few, many = (sidebands(cell(), f".hb 100meg {count}\n.hbac dec 2 1meg 1g") for count in (16, 32))
    yield "16 harmonics against 32", max(abs(a[column] - b[column]) / max(abs(v) for c, v in b.items() if c.startswith("v(")) for a, b in zip(few, many) for column in a if column.startswith("v("))


PAIR = ("vdd vdd 0 1.5\nvs s1 0 0.75 ac 1\nrs s1 ip 1k\nvb in 0 0.75\nvc ck 0 sin(0.7 0.5 100meg)\nm1 a ip t 0 n w=5u l=0.2u\nm2 b in t 0 n w=5u l=0.2u\nmt t ck 0 0 n w=4u l=0.2u\n"
        "r1 vdd a 3k\nr2 vdd b 5k\nc1 a 0 50f\nc2 b 0 20f\n")
RING = (".model d d is=1e-14 n=1.05 cjo=5f rs=5\nvs s1 0 0 ac 1\nrs s1 a 50\nvl lo 0 sin(0 1.2 100meg)\nrl lo l1 50\nel l2 0 l1 0 -1\nrl2 l2 l3 50\nd1 a x d\nd2 x b d\nd3 b y d\nd4 y a d\n"
        "rx x l1 20\nry y l3 20\nra a 0 1k\nrb b 0 700\nca a 0 0.2p\ncb b 0 0.1p\n")


def pairs():
    decks = {"BSIM4 pair": ".model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=300 k1=0.5\n" + PAIR,
             "MOS1 pair": ".model n nmos level=1 vto=0.4 kp=300u lambda=0.1 cgso=0.3n cgdo=0.3n\n" + PAIR, "diode ring": RING}

    def one(job):
        name, plus, minus, orbit, card, about = job
        plots, said = run(decks[name] + f"e1 e 0 {plus} {minus} 1\n", orbit + "\n".join(f".{card} v({output}) vs dec 4 1k 1g{about}" for output in (f"{plus},{minus}", "e")))
        if said:
            raise ValueError(f"{name}, {card} v({plus},{minus}): {said}")
        (_, columns, rows), (_, _, others) = [plot for plot in plots if "oise" in plot[0]]
        return f"{name}, {card} v({plus},{minus})", max(abs(u - v) / max(abs(u), abs(v)) for row, other in zip(rows, others) for u, v in zip(row, other) if u != v) if rows != others else 0
    jobs = [(name, *nodes, *how) for name in decks for nodes in (("a", "b"), ("b", "a"), ("a", "0"), ("b", "0")) for how in (("", "pnoise", " 100meg"), (".hb 100meg 48\n", "hbnoise", ""))]
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        yield from pool.map(one, jobs)


def held():
    for farads in ("20f", "100f", "1p"):
        deck = (".model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=300\nvdd in 0 0.4\nvck ck 0 pulse(0 1.2 0 1n 1n 48n 100n)\nm1 in ck x 0 n w=2u l=0.1u\n"
                f"c1 x 0 {farads}\ni1 x 0 200n\nr1 x 0 10meg\n")
        (_, columns, rows), = run(deck, ".tran 0.1n 2u 1.9u 0.1n")[0]
        time, volts = (np.array([row[columns.index(name)].real for row in rows]) for name in ("time", "v(x)"))
        due = np.trapezoid(volts, time) / (time[-1] - time[0])
        for card in (".pss 10meg 256", ".pss 10meg 1024", ".hb 10meg 8", ".hb 10meg 32", ".hb 10meg 64"):
            plots, said = run(deck, card)
            if said:
                yield f"{farads}F, {card}: {said}", math.nan
                continue
            values = [row[plots[0][1].index("v(x)")].real for row in plots[0][2]]
            yield f"{farads}F, {card}: mean {values[0] if 'hb' in card else np.mean(values[:-1]):.4f} V for {due:.4f}", abs((values[0] if "hb" in card else np.mean(values[:-1])) / due - 1)


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    missed = 0
    for judge in (closed, pumped, gilbert, still, sixteen, pairs, held):
        name, line = judge.__name__, LINES.get(judge.__name__)
        if len(sys.argv) > 2 and not any(part in name for part in sys.argv[2:]):
            continue
        try:
            for case, off in judge():
                over = line is not None and not off <= line
                missed += over
                print(f"{'MISSED' if over else 'open  ' if line is None else 'ok    '} {name:8} {case}: {off:.1e}" + (f", line {line:g}" if line else ""), flush=True)
        except ValueError as why:
            missed += line is not None
            print(f"MISSED {name:8} did not complete: {why}", flush=True)
    raise SystemExit(missed > 0)


if __name__ == "__main__":
    main()
