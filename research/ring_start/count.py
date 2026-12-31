#!/usr/bin/env python3
"""How many oscillators that nobody pushes start by themselves, ours beside ngspice (docs/DECISIONS.md T19).

    python3 -I count.py <circuit-spice> [<ngspice>]      each kind at 20 supplies drawn by seed, from its operating point and with `uic`

Rings of 3, 5, 11 and 31 inverters alike (level 1), the supply constant or switched on within a nanosecond, and a cross-coupled pair with two
coils. Started: the last half of the run swings by over 1 V, the pair's by over 0.1 V."""
import concurrent.futures
import os
import random
import subprocess
import sys
import tempfile

CARDS = (".model n nmos level=1 vto=0.5 kp=200u lambda=0.05 tox=4n cgso=0.3n cgdo=0.3n cj=1m\n"
         ".model p pmos level=1 vto=-0.5 kp=80u lambda=0.05 tox=4n cgso=0.3n cgdo=0.3n cj=1m\n")
DRAWN = 20


def ring(stages, supply, volts):
    text = CARDS + (f"vdd vdd 0 {volts:.6f}\n" if supply == "constant" else f"vdd vdd 0 pulse(0 {volts:.6f} 0.1n 1n 1n 1 2)\n")
    for k in range(stages):
        a, b = f"n{k}", f"n{(k + 1) % stages}"
        text += f"mp{k} {b} {a} vdd vdd p w=2u l=0.18u ad=1p as=1p pd=5u ps=5u\nmn{k} {b} {a} 0 0 n w=1u l=0.18u ad=.5p as=.5p pd=3u ps=3u\nc{k} {b} 0 1f\n"
    return text, 2.5 * stages, 1.0


def pair(volts):
    return CARDS + (f"vdd vdd 0 {volts:.6f}\nl1 vdd n0 2n\nl2 vdd n1 2n\nr1 vdd n0 2k\nr2 vdd n1 2k\nc1 n0 0 1p\nc2 n1 0 1p\n"
                    "m1 n0 n1 t 0 n w=40u l=0.18u\nm2 n1 n0 t 0 n w=40u l=0.18u\nit t 0 3m\n"), 60, 0.1


def started(program, theirs, case, more):
    text, end, least = case
    with tempfile.TemporaryDirectory() as folder:
        deck, out = os.path.join(folder, "deck.cir"), os.path.join(folder, "out")
        body = f"* unpushed\n{text}.tran {end / 2000:.4f}n {end}n{more}\n"
        with open(deck, "w") as file:
            file.write(body + (f".control\nset wr_singlescale\nrun\nwrdata {out} v(n0)\nquit\n.endc\n.end\n" if theirs else ".print tran v(n0)\n.end\n"))
        subprocess.run([program, "-b", deck] if theirs else [program, deck, f"out={out}", "threads=1"], capture_output=True, stdin=subprocess.DEVNULL, timeout=300)
        rows, column = [], 1
        for line in open(out):
            words = line.replace(",", " ").split()
            if words and words[0] == "time":
                column = words.index("v(n0)")
            elif words:
                rows.append((float(words[0]), float(words[column])))
    late = [volts for time, volts in rows if time > rows[-1][0] / 2]
    return max(late) - min(late) > least


def main():
    programs = [(sys.argv[1], False)] + [(path, True) for path in sys.argv[2:3]]
    random.seed(5)
    kinds = {f"ring of {stages}, supply {supply}": [ring(stages, supply, 1.8 * (1 + 0.02 * random.random())) for _ in range(DRAWN)]
             for stages in (3, 5, 11, 31) for supply in ("constant", "switched on")}
    kinds["cross-coupled pair"] = [pair(1.8 + 0.02 * random.random()) for _ in range(DRAWN)]
    total = [0] * len(programs)
    with concurrent.futures.ThreadPoolExecutor() as pool:
        for more in ("", " uic"):
            for name, cases in kinds.items():
                found = [sum(pool.map(lambda case: started(program, theirs, case, more), cases)) for program, theirs in programs]
                total = [a + b for a, b in zip(total, found)]
                print(f"{name + (', uic' if more else ''):40s}", "   ".join(f"{count} of {len(cases)}" for count in found), flush=True)
    print("all", total, "of", 2 * DRAWN * len(kinds))


if __name__ == "__main__":
    main()
