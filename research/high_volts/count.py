#!/usr/bin/env python3
"""count.py circuits|rest <circuit-spice> [another]   a junction beside volts, where Newton's test on voltages lets it pass on its way (docs/DECISIONS.md T20, C12).

circuits: five converters and clamps, scaled to stand at 5 to 1,000 V, against the same program run carefully: how far the least and the greatest of a node and of
the coil's current are off, and their rms, in shares of the careful run's swing. rest: 400 drawn networks of diodes, zeners and bipolars at 48 to 1,000 V by `.op` and
`.dc`, as typed against `reltol=1e-7`: which are off by over a hundredth of the supply. A program that says NOT COMPLETE has stopped. Needs numpy. Counts, no clock."""
import os, random, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
import numpy as np

SWITCH = ".MODEL SM SW(VT=0.5 VH={} RON={} ROFF={})\n"


def boost(v):
    s = v / 100
    return f"VIN in 0 SIN(0 {325 * s} 50)\nBR r 0 V=ABS(V(in))+0.1\nL1 r x 500U\nS1 x 0 g 0 SM\nVG g 0 PULSE(0 1 0 50N 50N 4U 10U)\nD1 x out D\nCO out 0 100U\nRL out 0 400\n" \
        + SWITCH.format(0, 1, 1e9) + f".MODEL D D(IS=1E-9 N=1.8 RS=0.05 CJO=50P TT=50N BV={600 * s} IBV=10U)\n", "v(out)", 0.2e-6, 1e-3, 2e-8


def zener(v):
    s = v / 60
    return f"V1 in 0 {12 * s}\nR1 in a {10 * s}\nL1 a d {.01 * s}\nS1 d 0 g 0 SM\nVG g 0 PULSE(1 0 5M 1U 1U 5M 20M)\nC1 d 0 {1e-10 / s}\nD1 0 d D\n" \
        + SWITCH.format(.1, .1, 1e7 * s) + f".MODEL D D(BV={v} IBV=1M)\n", "v(d)", 1e-5, 1e-2, 1e-6


def relay(v):
    s = v / 60
    return f"VCC c0 0 {24 * s}\nVIN in 0 PULSE(0 5 1M 1U 1U 10M 30M)\nRB in b 1K\nQ1 c b 0 Q\nL1 c0 x {.05 * s}\nRL x c {100 * s}\nD1 0 c D\n.MODEL D D(BV={v} IBV=1M RS=1 CJO=50P)\n" \
        ".MODEL Q NPN(IS=1E-12 VAF=100 RB=2 RC=0.1 RE=0.02 CJE=250P CJC=150P TF=20N TR=1U)\n", "v(c)", 1e-5, 2e-2, 1e-6


def rectifier(v):
    s = v / 92
    return f"VIN in 0 {10 * s}\nR1 in a {10 * s}\nL1 a b {.01 * s}\nS1 b 0 g 0 SM\nVG g 0 PULSE(1 0 1M 1U 1U 10M 20M)\nD1 b c D\nC1 c 0 {1e-6 / s}\nR2 c 0 {1e4 * s}\n" \
        + SWITCH.format(0, 1, 1e9) + f".MODEL D D(IS=7.02767N RS=0.0341512 N=1.80803 BV={1000 * s} IBV=5E-08 CJO=1E-11 VJ=0.7 M=0.5 TT=1E-07)\n", "v(b)", 1e-5, 4e-3, 5e-8


def rings(v):
    return f"vs s 0 pulse({-1.47 * v} {1.4 * v} 1u 10n 10n 1u 3u)\nl1 s y 5u\nd1 y out d\nvout out 0 {v}\n.model d d is=4e-12 rs=7m cjo=112p\n", "v(y)", 2e-8, 2e-5, 1e-9


def network(seed):
    r = random.Random(seed)
    v, n = r.choice([48, 100, 200, 400, 1000]), r.randint(3, 8)
    nodes, pick = ["a"] + [f"n{k}" for k in range(n)], lambda a, c: a * (c / a) ** r.random()
    body = f"V1 a 0 {v}\n" + "".join(f"R{k} {nodes[k]} {nodes[k + 1]} {pick(10, 1e5):.4g}\n" for k in range(n)) + f"RE {nodes[-1]} 0 {pick(100, 1e5):.4g}\n"
    for k in range(r.randint(2, 7)):
        p, q = r.sample(nodes + ["0"], 2)
        body += f"D{k} {p} {q} D{r.choice('ABZY')}\n" if r.random() < .75 else f"Q{k} {p} {q} {r.choice(nodes[1:] + ['0'])} QN\n"
    body += "".join(f"RG{k} {nodes[k + 1]} 0 1e7\n" for k in range(n))
    return body + f".model DA D(IS=1E-14)\n.model DB D(IS=1E-9 N=1.8 RS=0.05)\n.model DZ D(BV={v * .6:g} IBV=1M)\n.model DY D(IS=1e-12 N=0.05 RS=1M)\n.model QN NPN(IS=1E-14 BF=100 VAF=100)\n", v


def run(program, text):
    """The last plot of `text`, its columns by name, or None where the program stopped."""
    with tempfile.TemporaryDirectory() as d:
        open(d + "/deck.cir", "w").write("count\n" + text + ".end\n")
        done = subprocess.run([program, "deck.cir", "out=o.raw", "format=raw", "threads=1"], cwd=d, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=900)
        if "NOT COMPLETE" in done.stdout + done.stderr or not os.path.exists(d + "/o.raw"): return None
        head, _, data = open(d + "/o.raw", "rb").read().rpartition(b"Binary:\n")
    head = head.decode("latin1")
    n, points = (int(re.findall(rf"No\. {w}: *(\d+)", head)[-1]) for w in ("Variables", "Points"))
    names = [line.split()[1].lower() for line in head.rpartition("Variables:\n")[2].splitlines()[:n]]
    return dict(zip(names, np.frombuffer(data[:8 * n * points]).reshape(points, n).T))


def circuit(make, v, programs):
    text, node, step, end, fine = make(v)
    careful = run(programs[0], text + f".options reltol=1e-6 vntol=1e-8 abstol=1e-13 trtol=1\n.tran {step} {end} 0 {fine}\n")
    t, out = np.linspace(0, end, 4001), []
    for program in programs:
        got = run(program, text + f".tran {step} {end}\n")
        if got is None: out.append("stops"); continue
        shares = []
        for column in (node, "i(l1)"):
            a, c = got[column], careful[column]
            shares += [(a.min() - c.min()) / np.ptp(c), (a.max() - c.max()) / np.ptp(c), np.sqrt(np.mean((np.interp(t, got["time"], a) - np.interp(t, careful["time"], c)) ** 2)) / np.ptp(c)]
        out.append(f"{len(got['time'])} points" + "".join(f" {s:+.3g}" for s in shares))
    return f"{make.__name__} {v} V | " + " | ".join(out)


def rest(seed, program):
    text, v = network(seed)
    off = []
    for ask in (".op\n", f".dc V1 0 {v} {v / 40}\n"):
        a, c = (run(program, text + options + ask) for options in ("", ".options reltol=1e-7 vntol=1e-9 abstol=1e-15 itl1=1000 itl2=500\n"))
        off.append(None if a is None or c is None else max(float(np.abs(a[k] - c[k]).max()) for k in a if re.match(r"v\((a|n\d)\)", k)) / v)
    return off


if __name__ == "__main__":
    with ThreadPoolExecutor(8) as pool:
        if sys.argv[1] == "circuits":
            print("circuit | of each program its points, then of the node and of the coil's current: the least, the greatest, the rms")
            for line in pool.map(lambda job: circuit(*job, sys.argv[2:]), [(m, v) for m in (boost, zener, relay, rectifier, rings) for v in (5, 12, 24, 48, 100, 400, 1000)]): print(line, flush=True)
        else:
            for program in sys.argv[2:]:
                rows = list(pool.map(lambda seed: rest(seed, program), range(400)))
                for k, what in enumerate((".op", ".dc")): print(program, what, sum(r[k] is not None for r in rows), "end; off by over a hundredth of the supply:", [s for s, r in enumerate(rows) if r[k] is not None and r[k] > .01])
