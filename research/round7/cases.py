#!/usr/bin/env python3
"""The cases of round 7, letter b, that the testbed lacks. In research/testbed:

    python3 ../round7/cases.py race_100 race_3k digital_pll_use logic_10k ...

race_<n>     my own: pairs of inverter paths of nearly equal delay race into a latch of two NAND gates, whose outputs drive six
             more inverters each. The delays differ by a few ps, one way or the other, so that a crude copy of the circuit
             lets some latches fall to the wrong side. Two races a run.
adders_9k    the ghost's second line: eight 32-bit ripple adders of NAND gates at 0.8 V, whose carry runs through 64 levels.
u_ring_10k   the same: 190 free rings of unlike lengths (letter evaluations' unseen deck, new to the ghost).
digital_pll_use   the layout as the chip uses it (campaign/matrix/in_use.py, branch rest), from the start that batch settled.
"""
import json, os, sys
import numpy as np
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__)); RESEARCH = os.path.dirname(HERE)
os.environ.setdefault("TESTBED_DATA", "/home/claude/work/testbed-data"); os.environ["MATRIX_DATA"] = os.environ["TESTBED_DATA"]
sys.path[:0] = [os.path.join(RESEARCH, "testbed")]
import cases, compare  # noqa: E402


def race(pairs):
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vgo", "go", "0", 0.0, compare.SUPPLY, 50e-12, 20e-12, 20e-12, 480e-12, 1e-9)
    for k in range(pairs):
        for side in "ab":
            # A swing of 1 fF in the loads along eight stages: a few ps between the two sides, its sign from pair to pair.
            extra = (0 if side == "a" else ((k * 7) % 11 - 5) * 0.1e-15)
            before = "go"
            for s in range(8):
                here = f"{side}{k}_{s}"
                d.inverter(before, here)
                d.c(here, "0", 2e-15 + (k % 4) * 0.5e-15 + extra)
                before = here
        d.nand2(f"a{k}_7", f"r{k}", f"q{k}")
        d.nand2(f"b{k}_7", f"q{k}", f"r{k}")
        for side in "qr":
            before = f"{side}{k}"
            for s in range(6):
                d.inverter(before, f"{side}{k}_{s}")
                before = f"{side}{k}_{s}"
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def adders(words=8, bits=32):
    """Every word adds two numbers whose bits switch at one clock or stay; the carry of one word's top bit is nobody's."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    for k in range(4): d.vpulse(f"vp{k}", f"p{k}", "0", 0.0, compare.SUPPLY, (40 + 170 * k) * 1e-12, 20e-12, 20e-12, (700 + 90 * k) * 1e-12, (1500 + 180 * k) * 1e-12)
    for w in range(words):
        carry = f"p{w % 4}"
        for b in range(bits):
            t, x, y = f"w{w}b{b}", f"p{(w + b * 3 + 1) % 4}" if b % 5 == w % 5 else "vdd", "0" if b % 7 else f"p{(w + 2) % 4}"
            y = "vdd" if y == "0" and x != "vdd" and b % 2 else y
            d.nand2(x, y, t + "a"); d.nand2(x, t + "a", t + "b"); d.nand2(y, t + "a", t + "c"); d.nand2(t + "b", t + "c", t + "p")
            d.nand2(t + "p", carry, t + "d"); d.nand2(t + "p", t + "d", t + "e"); d.nand2(carry, t + "d", t + "f"); d.nand2(t + "e", t + "f", t + "s")
            d.nand2(t + "a", t + "d", t + "o")
            carry = t + "o"
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def unseen(name):
    sys.path[:0] = [os.path.join(RESEARCH, "campaign", "evaluations")]
    import own
    return own.at_supply(0.8, adders) if name == "adders_9k" else own.UNSEEN[name]()


def layout_in_use(name):
    sys.path[:0] = [os.path.join(RESEARCH, "campaign", "matrix")]
    import designs, in_use, layouts, subprocess
    base, ports, length, deck, _, _ = getattr(in_use, name)()
    if not os.path.exists(os.path.join(layouts.DESIGNS, f"ckt_{base}.pkl")):
        subprocess.run([sys.executable, "-I", os.path.join(RESEARCH, "testbed", "sky130.py"), layouts.DESIGNS, base], check=True)
    for folder in ("designs", "cases"): os.makedirs(os.path.join(cases.DATA, folder), exist_ok=True)
    designs.write(base)
    path = os.path.join(cases.DATA, "cases", name)
    open(path + ".txt", "w").writelines(in_use.text(base, ports, deck, length, 1e-11))
    x = np.load(os.path.join(HERE, "start", name + ".npz"))["x"]
    with open(path + ".ngspice", "wb") as out:
        np.array([1, x.size], np.int64).tofile(out); np.concatenate([[0.0], x]).tofile(out)
    print(name, x.size, "nodes; one row of ngspice: the start", flush=True)


if __name__ == "__main__":
    shared = cases.describe
    cases.describe = lambda name: unseen(name) if name in ("adders_9k", "u_ring_10k") else race(max(2, round(int(name[5:].replace("k", "000")) / 64))) if name.startswith("race_") else shared(name)
    cases.RECORD = os.path.join(cases.DATA, "round7-b.json")
    known = json.load(open(os.path.join(RESEARCH, "testbed", "cases.json")))
    for name in sys.argv[1:]:
        if name.endswith("_use"): layout_in_use(name); continue
        record = json.load(open(cases.RECORD)) if os.path.exists(cases.RECORD) else {}
        base = os.path.join(cases.DATA, "cases", name)
        if name in known and os.path.exists(base + ".fine"): continue
        cases.make(name, False, record)
