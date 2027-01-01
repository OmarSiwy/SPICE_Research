#!/usr/bin/env python3
"""Oscillators of formulas that nobody pushes, and formulas that rest at the edge of where they have a value (docs/DECISIONS.md T24).

    python3 -I formulas.py rings <circuit-spice> [<ngspice 47>]     64 rings and tanks by B, E and G that rest elsewhere than at 0 V, and 26 that rest there
    python3 -I formulas.py edges <circuit-spice> <the program before>     100 roots, logarithms, powers, arcs and differences drawn by seed: what each did before

*rings:* 3, 5 and 7 stages by five ways to write one, and a tank beside a negative conductance. Each gain is over what a ring needs by hand (1 / cos(pi / n) a
stage), so each must swing. Its period is held against a careful run, steps of a tenth and reltol=1e-6, of ngspice where there is one, pushed there by an `.ic` on
one node. *edges:* every node stands where the formula just has a value, at 0 V or at some volts, alone, behind a resistor or beside another node. Nothing moves, so
each answer is that of a program without a trace (70c7a3e0, the last one before T19), but for the trace of the nodes that no formula reads."""
import concurrent.futures
import math
import os
import random
import subprocess
import sys
import tempfile

STAGE = {"b": "b1 x 0 v={m}-{s}*tanh({g}*(v(i)-{m}))", "e": "e1 x 0 value={{{m}-{s}*tanh({g}*(v(i)-{m}))}}",
         "g": "g1 0 x value={{1m*({m}-{s}*tanh({g}*(v(i)-{m})))}}\nrg x 0 1k", "ratio": "b1 x 0 v=2*{m}/(1+(abs(v(i))/{m})^{h})",
         "diode": "b1 y 0 v={m}-{a}*(v(i)-{m})\nrd y x 100\nd1 x hi dm\nd2 lo x dm\nvh hi 0 {u}\nvl lo 0 {l}"}


def rings():
    """Name, the volts it rests at, the node to look at, the cards, the longest step and the end."""
    for kind, form in STAGE.items():
        for n in (3, 5, 7):
            for m in (0, 0.9, 2.5):
                for more in (1.5, 6):
                    if kind == "ratio" and m == 0:
                        continue
                    a = more / math.cos(math.pi / n)
                    card = form.format(m=m, s=2.0, g=a / 2, a=a, h=round(2 * a, 3), u=m + 1.5, l=m - 1.5)
                    calls = "\n".join(f"x{i} n{i} n{(i + 1) % n} stage" for i in range(n))
                    yield f"{kind} {n} {m} {more}", m, "n0", f".subckt stage i o\n{card}\nr1 x o 1k\nc1 o 0 1n\n.ends\n{calls}\n.model dm d\n", 20e-9 * n, 40e-6 * n
    for m in (0, 0.5, 2):
        for g in (1.5, 4):
            yield f"tank {m} {g}", m, "a", f"vb b 0 {m}\nl1 b a 1u\nc1 a 0 1n\nrp a b 1k\ng1 a b value={{-{g}m*tanh(v(a,b))}}\n", 2e-9, 60e-6


def drawn(draw):
    """The cards of a formula at its edge; `edge` of node a, or of a and b."""
    at = draw.choice([0, 0, 1, -1, 2.5])
    shift = f"v(a)-{at}" if at > 0 else f"v(a)+{-at}" if at < 0 else "v(a)"
    edge = draw.choice([f"sqrt({shift})", f"({shift})**0.5", f"({shift})^0.5", f"pwr({shift},0.5)", f"pow({shift},0.7)", f"max(-9,ln({shift}))", f"max(-9,log10({shift}))",
                        f"acos({shift}+1)", f"asin(-1-({shift}))", f"acos(({shift})/2+1)", "sqrt(v(a)-v(b))", "sqrt(v(b,a))", "sqrt(v(a)*v(a)-v(b)*v(b))",
                        "(v(a)>v(b) ? 2 : 0)", "(v(a)<v(b) ? 2 : -1)", "(v(a)==v(b) ? 1 : 0)", "sgn(v(a)-v(b))", "(v(a)-v(b))**0.5", "max(-9,ln(v(a)-v(b)))"])
    ohms, farads = 10 ** draw.uniform(2, 5), 10 ** draw.uniform(-12, -8)
    text = ""
    for node in "ab":
        behind = draw.choice(["", "", "x"])
        text += f"v{node} s{node} 0 {2 * at}\nr{node}1 s{node} {node}{behind} {ohms:.4g}\nr{node}2 {node}{behind} 0 {ohms:.4g}\n"
        text += f"c{node} {node}{behind} 0 {farads:.4g}\n" + (f"r{node}3 {node}x {node} {10 ** draw.uniform(1, 4):.4g}\n" if behind else "")
    text += draw.choice([f"b1 q 0 v={{{edge}}}\nr1 q 0 1k\n", f"e1 y 0 value={{{edge}}}\nr1 y q 1k\nc1 q 0 1n\n", f"g1 0 q value={{1m*({edge})}}\nr1 q 0 1k\nc1 q 0 1p\n", f"b1 0 q i={{1m*({edge})}}\nr1 q 0 1k\n"])
    return text, farads * ohms


def run(program, text, folder, tag, theirs=False):
    """The wave, a list of rows behind their names, and the file as it is; None where there is none."""
    deck, out = os.path.join(folder, tag + ".cir"), os.path.join(folder, tag + ".out")
    with open(deck, "w") as file:
        file.write("formulas\n" + text + (f".control\nset wr_singlescale\nset wr_vecnames\nrun\nwrdata {out} " + " ".join(theirs) + "\nquit\n.endc\n" if theirs else "") + ".end\n")
    try:
        ended = subprocess.run([program, "-b", deck] if theirs else [program, deck, f"out={out}", "threads=1"], capture_output=True, stdin=subprocess.DEVNULL, timeout=120)
    except subprocess.TimeoutExpired:
        return None
    if not os.path.exists(out) or not theirs and ended.returncode != 0:
        return None
    data = open(out).read()
    lines = [line.replace(",", " ").split() for line in data.split("\n") if line.strip()]
    return [[word.lower() for word in lines[0]]] + [[float(word) for word in line] for line in lines[1:]], data


def period(wave, node):
    """The mean distance of the last ten rises through the middle, and the swing of the last two fifths; None for one that stands."""
    column = wave[0].index(f"v({node})")
    rows = [(row[0], row[column]) for row in wave[1:]]
    late = [volts for time, volts in rows if time > 0.6 * rows[-1][0]]
    least, most = min(late), max(late)
    if most - least < 2e-3 * max(abs(least), abs(most), 1e-3):
        return None
    middle, band, rises, armed = (least + most) / 2, 0.15 * (most - least), [], False
    for (before, low), (time, high) in zip(rows, rows[1:]):
        armed = armed or low < middle - band
        if armed and low < middle <= high:
            rises.append(before + (time - before) * (middle - low) / (high - low))
            armed = False
    rises = rises[-11:]
    return (rises[-1] - rises[0]) / (len(rises) - 1) if len(rises) > 2 else None


def ring(case, program, theirs):
    name, rest, node, text, step, end = case
    with tempfile.TemporaryDirectory() as folder:
        typed = run(program, f"{text}.tran {step:g} {end:g}\n.print tran v({node})\n", folder, "typed")
        push = f"{text}.ic v({node})={rest + 0.05}\n.options reltol=1e-6 vntol=1e-9 abstol=1e-14\n.tran {step / 10:g} {end:g} 0 {step / 10:g}\n"
        careful = run(theirs, push, folder, "careful", [f"v({node})"]) if theirs else run(program, push + f".print tran v({node})\n", folder, "careful")
        plain = run(theirs, f"{text}.tran {step:g} {end:g}\n", folder, "plain", [f"v({node})"]) if theirs else None
        return name, rest, *(wave and period(wave[0], node) for wave in (typed, careful, plain))


def edge(case, program, before):
    text, constant = case
    with tempfile.TemporaryDirectory() as folder:
        text += f".tran {constant / 20:g} {10 * constant:g}\n"
        ours, old = run(program, text, folder, "ours"), run(before, text, folder, "old")
    if not ours or not old:
        return text, "no answer from either" if not ours and not old else "no answer" if not ours else "no answer before"
    if ours[1] == old[1]:
        return text, "the same bytes"
    far = max((abs(one - two) for now, then in zip(ours[0][1:], old[0][1:]) for one, two in zip(now[1:], then[1:])), default=0)
    return text, "the same within 1e-12 V" if far < 1e-12 and len(ours[0]) == len(old[0]) else f"other, by {far:.1e} V"


def main():
    what, program, other = sys.argv[1], sys.argv[2], (sys.argv[3:] + [None])[0]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        if what == "edges":
            draw = random.Random(7)
            told = list(pool.map(lambda case: edge(case, program, other), [drawn(draw) for _ in range(100)]))
            for text, said in told:
                if said.startswith("other") or said == "no answer":
                    print(said, "\n" + text)
            for said in sorted({said for _, said in told}):
                print(sum(one == said for _, one in told), said)
            return
        told = list(pool.map(lambda case: ring(case, program, other), rings()))
    for at_zero in (False, True):
        own = [row for row in told if (row[1] == 0) == at_zero]
        off = [(abs(ours / careful - 1), name) for name, _, ours, careful, _ in own if ours and careful]
        print("rest at 0 V:" if at_zero else "rest elsewhere:", len(own), "drawn,", sum(ours is not None for _, _, ours, _, _ in own), "start,", sum(plain is not None for *_, plain in own), "in ngspice;",
              sum(far < 0.01 for far, _ in off), "of", len(off), "have the careful period within 1%, the furthest", *(f"{far:.2%} {name}" for far, name in sorted(off)[-1:]))
        print("".join(f"   {name}: {ours} careful {careful} ngspice {plain}\n" for name, _, ours, careful, plain in own if not ours or not careful or abs(ours / careful - 1) >= 0.01), end="")


if __name__ == "__main__":
    main()
