#!/usr/bin/env python3
"""Circuits without an operating point: relaxation oscillators that are asked for a transient without `uic`, and decks with a fault (docs/DECISIONS.md T25).

    python3 -I restless.py swing <circuit-spice> [<ngspice 47>] [count=60] [seed=1] [show]     drawn oscillators by switches, comparators and pairs of transistors
    python3 -I restless.py fault <circuit-spice> <the program before> [count=60] [seed=1]     drawn decks with a fault, half of them with such an oscillator beside it

*swing:* ten kinds, each with its values drawn so that by hand it must swing, five to twelve times in its run: a switch that empties a capacitor, with the levels of a timer, as a lamp, by its
own current (csw), as a ring of inverters without hysteresis, as the lower half of a converter that keeps its own voltage; comparators by formula, a jump and a steep slope, and a timer whose
latch is one; an integrator that fires; a thyristor of two transistors. Counted: which run, and the period of the last turns against a run with `uic`, a tenth of the step and reltol=1e-6, of both programs.
*fault:* what is said and the code it ends with are to be those of the program before, to the letter."""
import concurrent.futures
import math
import os
import random
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from formulas import period, run  # noqa: E402
import subprocess  # noqa: E402


def near(draw, value, share=0.3):
    return value * draw.uniform(1 - share, 1 + share)


def oscillator(draw, kind):
    """Cards, the node to look at, and about the time of one turn."""
    r, c, v = 10 ** draw.uniform(3, 5), 10 ** draw.uniform(-10, -6), draw.choice([3.3, 5, 9, 12])
    ron = draw.choice([1, 10, 50])
    low, high = draw.uniform(0.2, 0.4) * v, draw.uniform(0.5, 0.75) * v
    band = f"vt={(low + high) / 2:.5g} vh={(high - low) / 2:.5g}"
    if kind == "switch":
        return f"v1 in 0 {v}\nr1 in c {r:.4g}\nc1 c 0 {c:.4g}\ns1 c 0 c 0 sm\n.model sm sw({band} ron={ron} roff=100meg)\n", "c", r * c
    if kind == "timer":
        return f"v1 in 0 {v}\nra in d {r:.4g}\nrb d c {near(draw, r):.4g}\nc1 c 0 {c:.4g}\ns1 d 0 c 0 sm\n.model sm sw({band} ron={ron} roff=100meg)\n", "c", 3 * r * c
    if kind == "lamp":
        r *= 10
        return f"v1 s 0 {near(draw, 120, 0.1):.4g}\nr1 s a {r:.4g}\nc1 a 0 {c:.4g}\ns1 a 0 a 0 neon\n.model neon sw(vt={near(draw, 75, 0.05):.4g} vh={near(draw, 15):.4g} ron=1k roff=1g)\n", "a", r * c
    if kind == "current":
        henry, i = 10 ** draw.uniform(-4, -2), v / 100
        return (f"v1 in 0 {v}\nr1 in a 80\nl1 a b {henry:.4g}\nr2 b d 20\nvs d 0 0\nw1 a 0 vs wm\nc1 a 0 {1e-3 * henry / 1e4:.4g}\n"
                f".model wm csw(it={draw.uniform(0.45, 0.6) * i:.4g} ih={draw.uniform(0.1, 0.25) * i:.4g} ron=1 roff=10meg)\n"), "a", 3 * henry / 60
    if kind == "ring":
        cards = "".join(f"r{k} in n{k} {near(draw, r):.4g}\nc{k} n{k} 0 {near(draw, c):.4g}\ns{k} n{k} 0 n{(k + 2) % 3} 0 sm\n" for k in range(3))
        return f"v1 in 0 {v}\n{cards}.model sm sw(vt={0.5 * v:.4g} vh=0 ron={r / 20:.4g} roff=100meg)\n", "n0", 3 * r * c
    if kind == "converter":
        henry, load = 10 ** draw.uniform(-5, -3.5), draw.choice([5, 10, 20])
        out = 0.4 * v
        farads = (20 * henry / load) / load * 5
        return (f"v1 in 0 {v}\ns1 in sw r out sm\nd1 0 sw dm\nl1 sw out {henry:.4g}\nc1 out x {farads:.4g}\nrx x 0 {near(draw, 0.2):.3g}\nr1 out 0 {load}\nvr r 0 {out:.4g}\n"
                f".model sm sw(vt=0 vh={0.02 * v:.4g} ron=0.05 roff=10meg)\n.model dm d(is=1e-9 rs=0.02)\n"), "out", 12 * henry / load
    if kind == "jump":
        return (f"v1 in 0 {v}\nb1 q 0 v=v(p)>v(n) ? {v} : 0\nrq q out 1k\ncq out 0 {c / 1000:.4g}\nrp in p {near(draw, 1e4):.4g}\nrg p 0 {near(draw, 1e4):.4g}\nrf out p {near(draw, 1e4):.4g}\n"
                f"rt out n {r + 1e4:.4g}\nct n 0 {c:.4g}\n"), "out", 1.5 * (r + 1e4) * c
    if kind == "slope":
        return f"b1 out 0 v={v}*tanh({10 ** draw.uniform(3, 5):.4g}*(v(p)-v(n)))\nr1 out p 10k\nr2 p 0 {near(draw, 1e4):.4g}\nrt out n {r:.4g}\nct n 0 {c:.4g}\n", "out", 2.2 * r * c
    if kind == "latch":
        return (f"v1 in 0 {v}\nra in d {r:.4g}\nrb d c {near(draw, r):.4g}\nct c 0 {c:.4g}\nb1 s 0 v=v(c)>{high:.4g} ? 1 : (v(c)<{low:.4g} ? 0 : v(q))\nrs s q 100\ncq q 0 {c / 1e4:.4g}\n"
                f"s1 d 0 q 0 dis\n.model dis sw(vt=0.5 vh=0.1 ron={ron} roff=100meg)\n"), "c", 3 * r * c
    if kind == "fires":
        return f"i1 0 c {v / r:.4g}\nc1 c 0 {c:.4g}\nr1 c 0 {100 * r:.4g}\ns1 c 0 c 0 sm\n.model sm sw({band} ron={ron} roff=1g)\n", "c", 0.35 * r * c
    # It fires on over 3.3 uA, what its base's resistor takes, and is held by no less than that and the gate's current over a gain of 150.
    v = draw.uniform(8, 15)
    least, most = (v - 0.9) / (3.3e-6 + v / 4700 / 150), (v / 2 - 0.7) / 3.3e-6
    r, c = math.sqrt(least * most), c / 10
    return (f"v1 in 0 {v:.4g}\nr1 in a {r:.4g}\nc1 a 0 {c:.4g}\nrg1 in g 4.7k\nrg2 g 0 4.7k\nq1 x g a pm\nq2 g x k nm\nrk k 0 47\nrx x k 200k\n"
            ".model pm pnp(is=1e-15 bf=100 cje=8p cjc=5p tf=0.4n rb=50)\n.model nm npn(is=1e-15 bf=150 cje=8p cjc=5p tf=0.4n rb=50)\n"), "a", r * c

KINDS = ("switch", "timer", "lamp", "current", "ring", "converter", "jump", "slope", "latch", "fires", "thyristor")


def faulty(draw, k):
    """A deck with a fault, and every other one with an oscillator beside it."""
    cards, _, turn = oscillator(draw, draw.choice(KINDS)) if k % 2 else ("v1 in 0 5\nr1 in c 1k\nc1 c 0 1u\nd1 c 0 dx\n.model dx d\n", "c", 1e-3)
    fault = draw.choice([f"i9 0 z {10 ** draw.uniform(-9, -3):.3g}\nc9 z 0 {10 ** draw.uniform(-12, -6):.3g}\n",
                         f"i9 in z {10 ** draw.uniform(-6, -3):.3g}\nc9 z 0 1n\nc8 z in 1n\n",
                         f"v8 z 0 {near(draw, 2):.3g}\nv9 z 0 {near(draw, 3):.3g}\nr9 z 0 1k\n",
                         f"v8 z y 1\nv9 z y {near(draw, 2):.3g}\nr9 z 0 1k\nr8 y 0 1k\n",
                         "v9 z 0 1\nl9 z 0 1m\n", "l8 z 0 1m\nl9 z 0 2m\nr9 z 0 1k\nv9 y 0 1\nl7 y 0 1m\n",
                         "r9 z 0\nr8 z in 1k\n", "c9 z 0\nr8 z in 1k\n", "d9 z 0 nowhere\nr9 z 0 1k\n", "s9 z 0 z 0 nowhere\nr9 z 0 1k\n", "d9 z 0 dn\nr9 z 0 1k\n.model dn d(is=)\n",
                         "v9 z 0 1\nr9 z y 1k\nc9 y 0 1n\n.ic v(z)=2\n", "v9 z 0 1\nr9 z y 1k\nl9 y x 1m\nr8 x 0 1k\n.ic v(y)=0.5 v(x)=0.2\n",
                         "b9 z 0 v=v(nobody)*2\nr9 z 0 1k\n", "q9 z y 0 qn\nr9 z y 1k\n.model qn qnp\n", "i9 z y 1m\nr9 z y2 1k\nr8 y 0 1k\nr7 y2 0 1g\nc7 y2 0 1p\ni7 0 w 1u\nc6 w y2 1p\n"])
    return cards + fault + f".tran {turn / 200:.4g} {8 * turn:.4g}\n"


def swings(case, program, theirs):
    cards, node, turn, kind = case
    # A slope has a point, at 0 V, and takes thirty of its time constants to leave it.
    end = (30 if kind == "slope" else 10) * turn
    with tempfile.TemporaryDirectory() as folder:
        plain = f"{cards}.tran {turn / 200:.4g} {end:.4g}\n"
        careful = f"{cards}.options reltol=1e-6 vntol=1e-9 abstol=1e-14\n.tran {turn / 200:.4g} {end:.4g} 0 {turn / 2000:.4g} uic\n"
        shown = f".print tran v({node})\n"
        waves = [run(program, plain + shown, folder, "ours"), run(program, careful + shown, folder, "careful")]
        waves += [run(theirs, plain, folder, "theirs", [f"v({node})"]), run(theirs, careful, folder, "theirs-careful", [f"v({node})"])] if theirs else [None, None]
        ends = [bool(wave) and wave[0][-1][0] > 0.999 * end for wave in waves]
        return kind, plain, ends, [period(wave[0], node) if ended else None for wave, ended in zip(waves, ends)]


def said(program, text, folder):
    deck = os.path.join(folder, "deck.cir")
    with open(deck, "w") as file:
        file.write("a fault\n" + text + ".end\n")
    try:
        ended = subprocess.run([program, deck, f"out={os.path.join(folder, 'out')}", "threads=1"], capture_output=True, stdin=subprocess.DEVNULL, timeout=300)
    except subprocess.TimeoutExpired:
        return "over its time", 0
    return (ended.stdout + ended.stderr).decode(), ended.returncode


def refused(text, program, before):
    with tempfile.TemporaryDirectory() as folder:
        return text, said(program, text, folder), said(before, text, folder)


def main():
    words = [word for word in sys.argv[1:] if "=" not in word]
    asked = dict(word.split("=") for word in sys.argv[1:] if "=" in word)
    what, program, other = words[0], words[1], (words[2:] + [None])[0]
    draw, count = random.Random(int(asked.get("seed", 1))), int(asked.get("count", 60))
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        if what == "fault":
            told = list(pool.map(lambda text: refused(text, program, other), [faulty(draw, k) for k in range(count)]))
            fails = [row for row in told if row[2][1] != 0]
            print(len(told), "drawn,", len(fails), "refused before;", sum(ours == old for _, ours, old in fails), "of them in the same words")
            for text, ours, old in fails:
                if ours != old:
                    print(text, "\nnow", ours[1], ours[0], "\nbefore", old[1], old[0])
            return
        cases = [(*oscillator(draw, KINDS[k % len(KINDS)]), KINDS[k % len(KINDS)]) for k in range(count)]
        told = list(pool.map(lambda case: swings(case, program, other), cases))
    for kind in KINDS:
        own = [row for row in told if row[0] == kind]
        off = [(abs(found[0] / truth - 1), abs(found[2] / truth - 1) if found[2] else None) for _, _, _, found in own if found[0] and (truth := found[1])]
        print(f"{kind:10s} {len(own)} drawn; run {sum(ends[0] for _, _, ends, _ in own)}, in ngspice {sum(ends[2] for _, _, ends, _ in own)}, swing {sum(bool(f[0]) for *_, f in own)}, in ngspice {sum(bool(f[2]) for *_, f in own)}; "
              f"off the careful period by at most {max([a for a, _ in off] or [0]):.2%}, ngspice {max([b for _, b in off if b is not None] or [0]):.2%}")
    worse = [row for row in told if row[2][2] and not row[2][0] or row[3][2] and not row[3][0]]
    far = [row for row in told if row[3][0] and row[3][1] and abs(row[3][0] / row[3][1] - 1) >= 0.01]
    print(len(told), "drawn,", len(worse), "run or swing in ngspice and not here,", len(far), "off by 1% and more")
    for kind, text, ends, found in (worse + far) if "show" in words else []:
        print(kind, ends, found, "\n" + text)


if __name__ == "__main__":
    main()
