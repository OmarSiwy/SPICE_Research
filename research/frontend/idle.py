#!/usr/bin/env python3
"""What a BSIM4 card may say and the engine's model does nothing with: every parameter of ngspice's 4.8 (`bsim4-defaults.tsv`) set
off its default once, alone, and one transistor asked in both: its four currents at rest, and at 1 MHz and 10 GHz from a volt at
its gate and one at its drain.

Usage: python3 -I idle.py <circuit-spice with BSIM4> <ngspice> [beside=<name=value,...>] [<parameter>...]
`beside`: what the card says besides, so that a mode's own parameters act (`beside=rgatemod=1`).
Prints `idle` where ngspice's answer moves by over a thousandth and ours does not, `off` where both move and are further apart
afterwards, and at the end how many moved in both alike and how many moved nothing in ngspice, which this cannot judge.
"""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
BODY = "vd d 0 1 {d}\nvg g 0 0.8 {g}\nvs s 0 0\nvb b 0 -0.2\nm1 d g s b n w=1u l=0.1u ad=0.2p as=0.2p pd=2u ps=2u nrd=1 nrs=1\n"
NAMES = [f"i(v{end})" for end in "dgsb"]
# Off a default of zero, and beside it for one that has a value.
STEPS = (1.0, 2.0, 0.1, 1e-3, 1e-6, 1e-9, -0.1, 1e3, 1e8, 1e14, 1e20)


def ask(program, mine, card):
    """The currents of a transistor with `card`; None where the program gives none."""
    out = []
    for d, g in (("", "ac 1"), ("ac 1", "")):
        text = "t\n" + BODY.format(d=d, g=g) + f".model n nmos level=54 version=4.8 {card}\n.option reltol=1e-6\n"
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "a.sp")
            if mine:
                open(path, "w").write(text + ".op\n.ac dec 1 1meg 10g\n.end\n")
                done = subprocess.run([program, path, f"out={folder}/o.csv", "threads=1"], capture_output=True, text=True, errors="replace", timeout=60)
                if done.returncode != 0:
                    return None
                head, row = [line.split(",") for line in open(f"{folder}/o.csv").read().splitlines()[:2]]
                out += [float(row[head.index(name)]) for name in NAMES]
                rows = [line.split(",") for line in open(f"{folder}/o.csv.2").read().splitlines()]
                for row in (rows[1], rows[-1]):
                    out += [float(row[rows[0].index(name + part)]) for name in NAMES for part in ("_re", "_im")]
            else:
                parts = " ".join(f"real({name}) imag({name})" for name in NAMES)
                # Two sessions: in a second run of one ngspice no longer holds a card to its limits (A2 over 1).
                for run in (f"op\nwrdata {folder}/o {' '.join(NAMES)}", f"ac dec 1 1meg 10g\nwrdata {folder}/a {parts}"):
                    open(path, "w").write(text + f".control\nset numdgt=12\nset wr_singlescale\n{run}\n.endc\n.end\n")
                    subprocess.run([program, "-b", path], capture_output=True, timeout=60)
                try:
                    out += [float(word) for word in open(f"{folder}/o.data" if os.path.exists(f"{folder}/o.data") else f"{folder}/o").read().split()[1:5]]
                    rows = [line.split() for line in open(f"{folder}/a.data" if os.path.exists(f"{folder}/a.data") else f"{folder}/a").read().splitlines()]
                except (OSError, ValueError):
                    return None
                for row in (rows[0], rows[-1]):
                    out += [float(word) for word in row[1:9]]
    return out


def apart(one, other):
    """The furthest of two answers, each number over the largest of its four or eight."""
    worst, at = 0.0, 0
    for size in (4, 8, 8) * 2:
        a, b = one[at:at + size], other[at:at + size]
        top = max(map(abs, a + b)) or 1
        worst = max(worst, max(abs(x - y) for x, y in zip(a, b)) / top)
        at += size
    return worst


def main():
    spice, ngspice, *words = sys.argv[1:]
    beside = " ".join(next((word[7:] for word in words if word.startswith("beside=")), "").split(","))
    asked = {word for word in words if "=" not in word}
    table = [line.rstrip("\n").split("\t") for line in open(os.path.join(HERE, "bsim4-defaults.tsv"))][1:]
    names = {row[0].lower(): row[4] for row in table if row[4] != "-" and row[0].lower() not in ("version", "type", "level")}
    mine, told = ask(spice, True, beside), ask(ngspice, False, beside)
    print(f"the card as it is: {apart(mine, told):.1e} apart")

    def judge(name):
        try:
            usual = float(names[name])
        except ValueError:
            usual = 0.0
        best = ("still", name, 0.0, 0.0, 0.0, 0.0)
        for value in ([usual * 1.2, usual * 0.8] if usual else []) + list(STEPS):
            card = f"{beside} {name}={value!r}"
            other = ask(ngspice, False, card)
            if other is None or any(x != x or abs(x) > 1e3 for x in other):
                continue
            moved = apart(told, other)
            if moved < 1e-3:
                continue
            ours = ask(spice, True, card)
            if ours is None:
                return ("refused", name, value, moved, 0.0, 0.0)
            here, between = apart(mine, ours), apart(ours, other)
            if here < 1e-3 * moved:
                return ("idle", name, value, moved, here, between)
            return ("off" if between > max(1e-3, 0.02 * moved) else "alike", name, value, moved, here, between)
        return best

    count = {}
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        for verdict, name, value, moved, here, between in pool.map(judge, [name for name in sorted(names) if not asked or name in asked]):
            count[verdict] = count.get(verdict, 0) + 1
            if verdict in ("idle", "off", "refused"):
                print(f"{verdict} {name}={value:g}: ngspice moves by {moved:.1e}, ours by {here:.1e}, then {between:.1e} apart", flush=True)
    print(count)


if __name__ == "__main__":
    main()
