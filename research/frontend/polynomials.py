#!/usr/bin/env python3
"""Drawn E, F, G and H by POLY and by TABLE, and formulas with currents in them: this reader's answer against ngspice's.

    python3 -I polynomials.py <circuit-spice> <ngspice with XSPICE> [count=100] [first=0]

The ngspice 47 of `flake.nix` is built without XSPICE and refuses POLY and TABLE; one of nixpkgs has it (45 was asked).
One deck a number, always the same one: three to five sources of drawn volts, each over a resistor; one controlled source of
a drawn letter, one to five controls and one coefficient up to all of an order; brackets and commas where a card may have
them. Compared are the operating point and the small signal of the output. Ends with 1 where one parts by more than 1e-5, or
is refused by one program alone.
"""
import math
import os
import random
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

BOUND = 1e-5


def deck(number):
    draw = random.Random(number)
    count = draw.randint(3, 5)
    lines = [f"polynomial {number}"]
    for at in range(1, count + 1):
        lines += [f"v{at} n{at} 0 dc {draw.uniform(-2, 2):.4g} ac {draw.uniform(0, 1):.3g}", f"r{at} n{at} 0 {draw.uniform(0.5, 3):.3g}"]
    kind = draw.choice(["poly"] * 6 + ["table", "formula"])
    letter = draw.choice("efgh")
    size = lambda: f"{draw.choice([-1, 1]) * 10 ** draw.uniform(-3, 0):.4g}"
    if kind == "formula" or (kind == "table" and letter in "fh"):
        a, b = draw.randint(1, count), draw.randint(1, count)
        lines.append(f"b1 out 0 {draw.choice('vi')}={size()}*i(v{a})*v(n{b}) + {size()}*i(v{b})**2 + {size()}*tanh(i(v{a}))")
    elif kind == "table":
        x, pairs = draw.uniform(-3, -2), []
        for _ in range(draw.choice([draw.randint(1, 8), draw.randint(9, 40)])):
            pairs.append(f"({x:.4g},{size()})")
            x += draw.uniform(0.1, 1.0)
        a, b = draw.sample(range(1, count + 1), 2)
        head = draw.choice([f"table {{v(n{a},n{b})}} = {' '.join(pairs)}", f"table {{v(n{a})*v(n{b})}} {' '.join(pairs)}"])
        lines.append(f"{letter}1 out 0 {head}")
    else:
        inputs = draw.randint(1, 5)
        order = draw.randint(1, {1: 12, 2: 5, 3: 3, 4: 2, 5: 2}[inputs])
        coefficients = draw.randint(2, math.comb(inputs + order, order))
        word = draw.choice([f"poly({inputs})", f"POLY {inputs}", f"poly( {inputs} )"])
        if letter in "eg":
            pairs = [(draw.randint(1, count), draw.choice([0, draw.randint(1, count)])) for _ in range(inputs)]
            style = draw.choice(["n{} n{}", "(n{},n{})", "n{},n{}"])
            controls = " ".join(style.format(*pair).replace("n0", "0") for pair in pairs)
        else:
            controls = " ".join(f"v{draw.randint(1, count)}" for _ in range(inputs))
        values = [size() if draw.random() < 0.8 else "0" for _ in range(coefficients)]
        lines.append(f"{letter}1 out 0 {word} {controls} {draw.choice([' ', ', ']).join(values)}")
    return lines + [f"r9 out 0 {draw.uniform(0.5, 2):.3g}"]


def ours(spice, lines, folder):
    path = os.path.join(folder, "ours.sp")
    values, said = [], ""
    for card in (".op", ".ac lin 1 1k 1k"):
        open(path, "w").write("\n".join(lines + [card, ".option reltol=1e-9 abstol=1e-15 vntol=1e-12", ".end", ""]))
        out = os.path.join(folder, "out.csv")
        if os.path.exists(out):
            os.remove(out)
        run = subprocess.run([spice, path, "out=" + out, "threads=1"], capture_output=True, text=True, timeout=60)
        said = run.stdout + run.stderr
        if run.returncode or not os.path.exists(out):
            return None, (re.findall(r"refused: .*", said) or [said[-200:]])[0]
        names, row = open(out).read().split("\n")[:2]
        row = dict(zip(names.split(","), row.split(",")))
        found = [value for name, value in row.items() if "v(out)" in name]
        values += [float(value) for value in found]
    return values, ""


def theirs(ngspice, lines, folder):
    path = os.path.join(folder, "ngspice.cir")
    control = [".control", "set numdgt=12", "option reltol=1e-9 abstol=1e-15 vntol=1e-12", "op", "print v(out)", "ac lin 1 1k 1k", "print real(v(out)) imag(v(out))", ".endc", ".end", ""]
    open(path, "w").write("\n".join(lines + control))
    run = subprocess.run([ngspice, "-b", path], capture_output=True, text=True, timeout=60, errors="replace")
    found = re.findall(r"^(?:v|real\(v|imag\(v)\(?out\)*\s*=\s*(\S+)", run.stdout, re.M)
    return ([float(value) for value in found], "") if len(found) == 3 else (None, (re.findall(r".*rror.*", run.stdout + run.stderr) or ["nothing"])[0][:150])


def main():
    spice, ngspice = sys.argv[1:3]
    given = dict(word.split("=") for word in sys.argv[3:])
    count, first = int(given.get("count", 100)), int(given.get("first", 0))

    def one(number):
        with tempfile.TemporaryDirectory() as folder:
            lines = deck(number)
            return number, lines, ours(spice, lines, folder), theirs(ngspice, lines, folder)

    bad, worst, both, letters = 0, 0.0, 0, {}
    with ThreadPoolExecutor(6) as pool:
        for number, lines, (mine, why), (other, error) in pool.map(one, range(first, first + count)):
            card = lines[-2]
            if mine is None or other is None:
                if mine is not other:
                    bad += 1
                    print(f"{number}: ours {mine or why}; ngspice {other or error}\n    {card}")
                continue
            both += 1
            letters[card[0]] = letters.get(card[0], 0) + 1
            scale = max(abs(value) for value in mine + other + [1e-9])
            off = max(abs(a - b) for a, b in zip(mine, other)) / scale
            worst = max(worst, off)
            if off > BOUND:
                bad += 1
                print(f"{number}: {off:.1e} apart, ours {mine}, ngspice {other}\n    {card}")
    print(f"{count} decks, {both} answered by both {letters}, worst {worst:.1e} apart, {bad} bad")
    sys.exit(bad > 0)


if __name__ == "__main__":
    main()
