#!/usr/bin/env python3
"""One solve a step without a device (DECISIONS SC14): two timing drivers, the same published bytes on circuits without a device and with, or not.
once.py <driver before> <driver after> <folder for the answers> <deck.txt>..."""
import random, re, subprocess, sys, os

BEFORE, AFTER, FOLDER = sys.argv[1:4]


def line(count, spread):
    """`count` sections of a resistor and a capacitor, their values within 10 to the +-`spread` of a kilohm and a picofarad."""
    of = random.Random(count + spread)
    yield from (f"node n{k}" for k in range(count + 1))
    yield "vpulse n0 0 0 1 1e-10 1e-11 1e-11 2e-9 5e-9"
    for k in range(count):
        yield f"r n{k} n{k + 1} {1e3 * 10 ** of.uniform(-spread, spread):.6g}"
        yield f"c n{k + 1} 0 {1e-12 * 10 ** of.uniform(-spread, spread) / (1 if spread else count ** 1.5):.6g}"
    yield f"tran 1e-11 2e-8 1e-10\nwatch n{count // 2} n{count}"


def net(side):
    """A supply net: resistors between neighbours, a capacitor a node, inductors to two sources, a third that pulses its middle."""
    at = lambda row, column: f"n{row * side + column}"
    yield from ["node a", "node b", "node p", *(f"node {at(r, c)}" for r in range(side) for c in range(side))]
    yield "vdc a 0 1\nvdc b 0 1\nvpulse p 0 0 0.5 1e-10 2e-11 2e-11 1e-9 3e-9"
    yield f"l a {at(0, 0)} 1e-10\nl b {at(side - 1, side - 1)} 1e-10\nr p {at(side // 2, side // 2)} 5"
    for r in range(side):
        for c in range(side):
            yield f"c {at(r, c)} 0 1e-13"
            if c + 1 < side: yield f"r {at(r, c)} {at(r, c + 1)} 0.5"
            if r + 1 < side: yield f"r {at(r, c)} {at(r + 1, c)} 0.5"
    yield f"tran 1e-11 1e-8 1e-10\nwatch {at(0, 0)} {at(side // 2, side // 2)}"


def answer(driver, deck, name, options):
    out = os.path.join(FOLDER, name)
    if os.path.exists(out): os.remove(out)
    ran = subprocess.run([driver, deck, out, options[0], "repeats=1", *options[1:]], capture_output=True, text=True)
    if not os.path.exists(out): return "no answer: " + ran.stderr.strip()[:60], (), 0
    text = open(out).read()
    rows = "\n".join(l for l in text.splitlines() if l.startswith(("row ", "status")))
    steps = re.search(r"steps accepted (\d+) rejected (\d+) iterations (\d+) factors (\d+)", text)
    return rows, steps.groups() if steps else (), int(re.search(r"run_ns (\d+)", text)[1]) if steps else 0


os.makedirs(FOLDER, exist_ok=True)
decks = sys.argv[4:]
for name, text in (("line_1000", line(1000, 0)), ("line_spread", line(300, 6)), ("net_30", net(30))):
    decks.append(os.path.join(FOLDER, name + ".txt")); open(decks[-1], "w").write("\n".join(text) + "\n")
apart = 0
for deck in decks:
    for options in (["workers=1"], ["workers=4"], ["workers=1", "integrator=step_machine"], ["workers=1", "published=updated"], ["workers=1", "method=gear2"]):
        (a, s, t), (b, u, v) = (answer(driver, deck, side, options) for driver, side in ((BEFORE, "before"), (AFTER, "after")))
        if not s: print(f"{os.path.basename(deck):22s} {' '.join(options):36s} {a} | {b}"); apart += a != b; continue
        same = a == b and s[:2] == u[:2] and a.count("row ") > 1; apart += not same
        print(f"{os.path.basename(deck):22s} {' '.join(options):36s} {'same bytes' if same else 'APART OR EMPTY'} {a.count('row '):8d} rows  accepted {s[:1]} iterations {s[2:3]} to {u[2:3]} factors {s[3:]}  {t / 1e6:.1f} to {v / 1e6:.1f} ms", flush=True)
sys.exit(apart != 0)
