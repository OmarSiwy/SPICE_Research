#!/usr/bin/env python3
"""Does the check behind `.hb` (DECISIONS P15) still tell a wave that is not the circuit's own, when its steps begin somewhere else than they did (P24)?

Usage: python3 fooled.py list <the program before> <the program now> [part of a name, or a kind]
       python3 fooled.py drawn <the program before> <the program now> <count> <seed>
Circuits with several answers a step, or whose period does not last: latches at their middle, Schmitt triggers, hysteresis, set and reset, dividers by two,
rings and tanks at rest, and the judges of P15. `list` says for each who warns, and how far a long transient, kicked by 100 nA, ends from the answer.
`drawn` draws bistable circuits and counts who is silent where the program before warns. Needs numpy and both programs with every model."""
import concurrent.futures
import random
import re
import subprocess
import tempfile
import itertools
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "periodic"))
import kept  # noqa: E402
from waves import Nothing, compare, run, shape  # noqa: E402

MOS = ".model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=0.03 k1=0.5\n.model p pmos level=54 version=4.8 toxe=1.8e-9 vth0=-0.35 u0=0.01 k1=0.5\n"


def inverter(name, i, o, rail="v", w=1):
    return f"mn{name} {o} {i} 0 0 n w={w}u l=0.1u\nmp{name} {o} {i} {rail} {rail} p w={2 * w}u l=0.1u\n"


def hertz(tone):
    return float(tone.replace("meg", "e6").replace("k", "e3").replace("g", "e9"))


def latch(farads, supply="sin(1.1 0.05 {t})", drive=""):
    return MOS + f"vdd v 0 {supply}\n" + inverter(1, "a", "b") + inverter(2, "b", "a") + f"c1 a 0 {farads}\nc2 b 0 {farads}\n" + drive


def schmitt_mos(farads, drive):
    """The six transistors of the textbook."""
    return (MOS + f"vdd v 0 1.1\nvin in 0 {drive}\nmn1 x in 0 0 n w=1u l=0.1u\nmn2 o in x 0 n w=1u l=0.1u\nmn3 v o x 0 n w=2u l=0.1u\n"
            f"mp1 y in v v p w=2u l=0.1u\nmp2 o in y v p w=2u l=0.1u\nmp3 0 o y v p w=4u l=0.1u\nc1 o 0 {farads}\n")


def schmitt_two(farads, drive, w=0.4):
    """Two inverters and a weak third back: a buffer with hysteresis."""
    return MOS + f"vdd v 0 1.1\nvin in 0 {drive}\nrin in a 20k\n" + inverter(1, "a", "b") + inverter(2, "b", "c") + f"rf c a 40k\nc1 a 0 {farads}\nc2 b 0 {farads}\nc3 c 0 {farads}\n"


def schmitt_ideal(farads, drive):
    """An amplifier of tanh with feedback, no transistor."""
    return f"vin in 0 {drive}\nr1 in p 10k\nr2 o p 20k\nb1 q 0 v='tanh(50*v(p))'\nr3 q o 100\nc1 o 0 {farads}\nc2 p 0 {farads}\n"


def cubic(farads, drive):
    """A conductance that falls between -0.58 and 0.58 V behind a resistor: three currents balance there."""
    return f"vin in 0 {drive}\nr1 in x 2k\nb1 x 0 i='-1m*v(x)+1m*v(x)*v(x)*v(x)'\nc1 x 0 {farads}\n"


def hysteresis_pair(drive, farads):
    """The Schmitt trigger of two bipolars over one emitter resistor."""
    return (f"vdd v 0 5\nvin in 0 {drive}\nrc1 v c1 2.2k\nrc2 v c2 1k\nra c1 b2 1k\nrb b2 0 10k\nre e 0 330\nrs in b1 1k\nq1 c1 b1 e q\nq2 c2 b2 e q\n.model q npn is=1e-15 bf=80\n"
            f"cc1 c1 0 {farads}\ncc2 c2 0 {farads}\n")


def set_reset(farads, period, width):
    """Two NORs that remember which of two pulses was the last."""
    t = period
    pulse = lambda delay: f"pulse(0 1.1 {delay * t:g} {t / 100:g} {t / 100:g} {width * t:g} {t:g})"
    nor = lambda k, a, b, o: f"mna{k} {o} {a} 0 0 n w=1u l=0.1u\nmnb{k} {o} {b} 0 0 n w=1u l=0.1u\nmpa{k} m{k} {a} v v p w=4u l=0.1u\nmpb{k} {o} {b} m{k} v p w=4u l=0.1u\n"
    return MOS + f"vdd v 0 1.1\nvs s 0 {pulse(0.2)}\nvr r 0 {pulse(0.7)}\n" + nor(1, "r", "qb", "q") + nor(2, "s", "q", "qb") + f"c1 q 0 {farads}\nc2 qb 0 {farads}\n"


def divider(farads, clock):
    """A master and a slave of gates and latches, the inverted output at the input: half of the clock."""
    gate = lambda k, a, b, on, off: f"mgn{k} {a} {on} {b} 0 n w=2u l=0.1u\nmgp{k} {a} {off} {b} v p w=2u l=0.1u\n"
    return (MOS + f"vdd v 0 1.1\nvck ck 0 {clock}\n" + inverter(1, "ck", "ckb", w=4) + gate(1, "qb", "a", "ckb", "ck") + inverter(2, "a", "b") + inverter(3, "b", "c", w=1) + gate(2, "c", "a", "ck", "ckb")
            + gate(3, "b", "d", "ck", "ckb") + inverter(4, "d", "q") + inverter(5, "q", "e") + gate(4, "e", "d", "ckb", "ck") + inverter(6, "q", "qb")
            + "".join(f"c{x} {x} 0 {farads}\n" for x in ("a", "b", "c", "d", "e", "q", "qb")))


def divider_of_currents(farads, tone, uneven):
    """Two latches of steered currents, each the other's input, turned about: half of the clock. Balanced, both pairs rest at their middle."""
    latch = lambda k, d, db, q, qb, ck, ckb: (f"rl{k} v {q} 4k\nrr{k} v {qb} {4 * uneven:g}k\ncl{k} {q} 0 {farads}\ncr{k} {qb} 0 {farads}\n"
        f"ma{k} {q} {db} s{k} 0 n w=2u l=0.1u\nmb{k} {qb} {d} s{k} 0 n w=2u l=0.1u\nmc{k} {q} {qb} h{k} 0 n w=2u l=0.1u\nmd{k} {qb} {q} h{k} 0 n w=2u l=0.1u\n"
        f"me{k} s{k} {ck} t{k} 0 n w=4u l=0.1u\nmf{k} h{k} {ckb} t{k} 0 n w=4u l=0.1u\nit{k} t{k} 0 100u\n")
    return (MOS + f"vdd v 0 1.5\nvc c 0 sin(0.8 0.3 {tone})\nvb cb 0 sin(0.8 -0.3 {tone})\n" + latch(1, "qb", "q", "m", "mb", "c", "cb") + latch(2, "m", "mb", "q", "qb", "cb", "c"))


def ring(stages, farads, supply, kick=""):
    return MOS + f"vdd v 0 {supply}\n" + "".join(inverter(k, f"n{k}", f"n{(k + 1) % stages}") + f"c{k} n{k} 0 {farads}\n" for k in range(stages)) + kick


def tank(drive):
    return f"l1 x 0 1u\nc1 x 0 1n\nb1 x 0 i='-4m*v(x)+1m*v(x)*v(x)*v(x)'\n{drive}\n"


def every():
    for tone, farads in itertools.product(("10meg", "100meg", "1g"), ("0.1f", "2f", "50f", "1p")):
        yield f"latch at its middle, {farads}, {tone}", "latch held", latch(farads, f"sin(1.1 0.05 {tone})"), tone, (8, 32)
    for tone, farads, amps in itertools.product(("10meg", "100meg"), ("2f", "50f"), ("1n", "100n", "1u", "5u", "20u", "60u", "200u")):
        yield f"latch, {amps}A into a, {farads}, {tone}", "latch driven", latch(farads, "1.1", f"ia 0 a sin(0 {amps} {tone})\n"), tone, (8, 32)
    for tone, farads, (mid, swing) in itertools.product(("1meg", "100meg"), ("0.1f", "5f", "200f"), ((0.55, 0.55), (0.55, 0.2), (0.4, 0.3), (0.7, 0.3))):
        yield f"Schmitt of six, {mid} {swing}, {farads}, {tone}", "Schmitt", schmitt_mos(farads, f"sin({mid} {swing} {tone})"), tone, (8, 32)
    for tone, farads, (mid, swing) in itertools.product(("1meg", "100meg"), ("0.1f", "5f"), ((0.55, 0.55), (0.55, 0.25), (0.4, 0.4), (0.7, 0.4))):
        yield f"buffer fed back, {mid} {swing}, {farads}, {tone}", "Schmitt", schmitt_two(farads, f"sin({mid} {swing} {tone})"), tone, (8, 32)
    for farads, (mid, swing) in itertools.product(("1f", "1p"), ((0, 1), (0, 0.6), (0.3, 0.6), (-0.3, 0.9), (0, 0.45))):
        yield f"tanh fed back, {mid} {swing}, {farads}", "Schmitt", schmitt_ideal(farads, f"sin({mid} {swing} 1meg)"), "1meg", (8, 32)
    for farads, (mid, swing) in itertools.product(("1f", "1p", "20p"), ((0, 2), (0, 1), (0.5, 1), (-0.5, 1.5), (0, 0.3), (1, 0.3), (0.2, 0.05))):
        yield f"cubic, {mid} {swing}, {farads}", "hysteresis", cubic(farads, f"sin({mid} {swing} 1meg)"), "1meg", (8, 32)
    for farads, (mid, swing) in itertools.product(("1p", "20p"), ((2, 1.5), (2, 0.6), (1.7, 0.6), (2.3, 1))):
        yield f"bipolar trigger, {mid} {swing}, {farads}", "hysteresis", hysteresis_pair(f"sin({mid} {swing} 100k)", farads), "100k", (8, 32)
    for farads, (tone, period) in itertools.product(("0.5f", "5f", "50f"), (("10meg", 1e-7), ("100meg", 1e-8))):
        yield f"set and reset, {farads}, {tone}", "memory", set_reset(farads, period, 0.1), tone, (8, 32)
    for farads, tone in itertools.product(("0.5f", "5f"), ("50meg", "1g")):
        t = 1 / hertz(tone)
        yield f"divider, sine, {farads}, {tone}", "divider", divider(farads, f"sin(0.55 0.55 {tone})"), tone, (8, 32)
        yield f"divider, pulse, {farads}, {tone}", "divider", divider(farads, f"pulse(0 1.1 0 {t / 50:g} {t / 50:g} {0.48 * t:g} {t:g})"), tone, (8, 32)
    for farads, tone, uneven in itertools.product(("5f", "50f"), ("100meg", "1g", "5g"), (1, 1.001, 1.02)):
        yield f"divider of currents, {farads}, {tone}, {uneven}", "divider", divider_of_currents(farads, tone, uneven), tone, (8, 32)
    for stages, farads, tone in itertools.product((3, 5), ("1f", "20f"), ("100meg", "1g", "7g")):
        yield f"ring of {stages} at rest, {farads}, {tone}", "oscillator at rest", ring(stages, farads, f"sin(1.1 0.02 {tone})"), tone, (8, 32)
        yield f"ring of {stages}, 1 uA, {farads}, {tone}", "oscillator at rest", ring(stages, farads, "1.1", f"ik 0 n0 sin(0 1u {tone})\n"), tone, (8, 32)
    for tone, amps in itertools.product(("1meg", "5meg", "5.03meg", "20meg"), ("1u", "100u", "10m")):
        yield f"tank, {amps}A, {tone}", "oscillator at rest", tank(f"i1 0 x sin(0 {amps} {tone})"), tone, (8, 32)
    for name, deck, tone, _, harmonics in kept.DECKS:
        yield name, "P15", deck, tone, harmonics


PERIODS = {"BSIM4": 20, "1 fF": 20, "1 pF": 20, "clocked": 40, "ring mixer": 60, "switched": 400}
def judged(case):
    name, kind, deck, tone, count = case
    said, plots = [], []
    for prog in sys.argv[2:4]:
        found, text = run(deck, f".hb {tone} {count}", prog)
        found = [plot for plot in found if "Harmonic" in plot[0]]
        if "NOT COMPLETE" in text or not found: said.append("no answer"); continue
        told = re.findall(r"not kept: (.*?) is off by ([0-9.]+)%", text)
        said.append(f"told {told[0][1]}%" if told else "unsolved" if "could not be compared" in text else "silent"); plots.append(found[0])
    if "no answer" in said: return name, kind, said, "", True
    same = len(plots) == 2 and np.array_equal(plots[0][2], plots[1][2])
    f = float(tone.split()[-1].replace("meg", "e6").replace("k", "e3").replace("g", "e9")); T = 1 / f
    free = tone.startswith("v(")
    node = next((n for n in ("x", "a", "q", "n0", "o", "c1", "p", "m") if re.search(rf"(?m)^[rcm]\w* .*\b{n}\b", deck)), None)
    cycles = next((n for start, n in PERIODS.items() if name.startswith(start)), 60) if kind == "P15" else 60
    kick = f"ikick 0 {node} pulse(0 100n 0 {T/100:g} {T/100:g} {T/5:g} 1)\n" if kind != "P15" or free else ""
    if free: return name, kind, said, "an oscillator's own, by kept.py", same
    try:
        long = [plot for plot in run(deck + kick, f".tran {T/1000:g} {cycles*T:g} {(cycles-2)*T:g} {T/1000:g}", sys.argv[3])[0] if "ransient" in plot[0]]
        if not long: return name, kind, said, "no transient", same
        truth = shape(long[0], T)
        _, columns, rows = plots[0]
        off, where, _ = compare({column: (rows[0, i].real, rows[1, i], 0, 0) for i, column in enumerate(columns) if i}, truth)
        name_, cols, r = long[0]; t = r[:, 0].real; grid = np.linspace(t[-1] - T, t[-1], 2001)
        drift = max(np.abs(np.interp(grid, t, r[:, i].real) - np.interp(grid - T * .999999, t, r[:, i].real)).max() / max(np.ptp(r[:, i].real), 1e-6) for i in range(1, len(cols)) if cols[i].startswith("v("))
        return name, kind, said, f"off {off:.1e} {where}" + (", does not repeat after a period" if drift > .05 else ""), same
    except Nothing as nothing: return name, kind, said, str(nothing), same
    except subprocess.TimeoutExpired: return name, kind, said, "transient over its time", same


def drawn(k):
    r = random.Random(int(sys.argv[5]) * 1000003 + k); far = lambda: f"{10 ** r.uniform(-17, -11):.3g}"
    tone = 10 ** r.uniform(5, 8); t = f"{tone:.4g}"
    def drive(mid, swing, unit=1):
        kind = r.choice(("sine", "sine", "sine", "two", "ramp"))
        if kind == "sine": return f"sin({mid:.4g} {swing:.4g} {t} 0 0 {r.uniform(0, 360):.3g})"
        T = 1 / float(t); a, b = mid - swing, mid + swing
        if kind == "ramp": x = r.uniform(.2, .8); return f"pulse({a:.4g} {b:.4g} {r.uniform(0, .3) * T:.5g} {x * T * .9:.5g} {(1 - x) * T * .9:.5g} {.05 * T:.5g} {T:.8g})"
        return f"pulse({a:.4g} {b:.4g} {r.uniform(0, .3) * T:.5g} {r.uniform(.05, .3) * T:.5g} {r.uniform(.05, .3) * T:.5g} {r.uniform(.1, .35) * T:.5g} {T:.8g})"
    kind = r.choice(("tanh", "tanh", "cubic", "cubic", "six", "buffer", "bipolar", "latch"))
    if kind == "tanh":
        text = f"vin in 0 {drive(r.uniform(-.3, .3), r.uniform(.2, 1.5))}\nr1 in p 10k\nr2 o p {r.uniform(12, 60):.4g}k\nb1 q 0 v='tanh({10 ** r.uniform(.6, 2.3):.4g}*v(p))'\nr3 q o 100\nc1 o 0 {far()}\nc2 p 0 {far()}\n"
    elif kind == "cubic":
        text = f"vin in 0 {drive(r.uniform(-.6, .6), r.uniform(.1, 2.5))}\nr1 in x {r.uniform(1.05, 8):.4g}k\nb1 x 0 i='-1m*v(x)+1m*v(x)*v(x)*v(x)'\nc1 x 0 {far()}\n"
    elif kind == "six": text = schmitt_mos(far(), drive(r.uniform(.4, .7), r.uniform(.15, .6)))
    elif kind == "buffer": text = schmitt_two(far(), drive(r.uniform(.4, .7), r.uniform(.15, .6)))
    elif kind == "bipolar": text = hysteresis_pair(drive(r.uniform(1.5, 2.5), r.uniform(.3, 1.5)), far())
    else: text = latch(far(), "1.1", f"ia 0 a sin(0 {10 ** r.uniform(-9, -3.5):.3g} {t})\n")
    n = r.choice((4, 8, 16, 32, 32, 50, 64, 100)); return f"{kind} {k}, {n}", f"t\n{text}.hb {t} {n}\n.end\n"

def asked(prog, text):
    with tempfile.TemporaryDirectory() as f:
        open(f + "/d.cir", "w").write(text)
        try: s = subprocess.run([prog, f + "/d.cir", f"out={f}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True, timeout=120); s = s.stdout + s.stderr
        except subprocess.TimeoutExpired: s = "NOT COMPLETE TIMEOUT"
        return s, open(f + "/o.raw", "rb").read() if os.path.exists(f + "/o.raw") else b""
def both(k):
    name, text = drawn(k)
    a, b = asked(sys.argv[2], text), asked(sys.argv[3], text)
    look = lambda s: ("not kept" in s, "could not be compared" in s, [float(x) for x in re.findall(r"is off by ([0-9.]+)%", s)], "NOT COMPLETE" in s or "refused" in s)
    return name, text, look(a[0]), look(b[0]), a[1] == b[1]


def table(part):
    kinds = {}
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        for name, kind, said, truth, same in pool.map(judged, [(f"{n}, {c}", k, d, t, c) for n, k, d, t, counts in every() for c in counts if part in n or part == k]):
            warned = [word not in ("silent", "no answer") for word in said]
            differs = warned[0] != warned[1] or not same or (said[0] == "no answer") != (said[1] == "no answer")
            row = kinds.setdefault(kind, [0] * 6)
            wrong = truth.startswith("off") and float(truth.split()[1]) > 1e-2
            for at, one in enumerate((True, said[0] == "no answer", warned[0], warned[1], wrong and not any(warned) and "no answer" not in said, differs)):
                row[at] += one
            print(f"{name:52} before {said[0]:14} now {said[1]:14} {truth}{'  <<<< DIFFERS' if differs else ''}", flush=True)
    for kind, row in kinds.items():
        print("{:20} asked {:3}, no answer {:3}, before warns {:3}, now {:3}, both silent and over 1% off the transient {:3}, differs {}".format(kind, *row))
    return any(row[5] for row in kinds.values())


def draws(count):
    answered = told = silent = louder = sentence = other = 0
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        for name, text, a, b, same in pool.map(both, range(count)):
            other += not same or a[3] != b[3]
            if a[3]:
                continue
            warns, now = a[0] or a[1], b[0] or b[1]
            answered, told, silent, louder, sentence = answered + 1, told + warns, silent + (warns and not now), louder + (now and not warns), sentence + (a[:2] != b[:2])
            if warns != now:
                print(name, a, b, text, sep="\n")
    print(f"{count} drawn, {answered} have an answer, {other} other bytes or an answer from one alone; warned of {told}; silent now {silent}; warned now alone {louder}; another sentence {sentence}")
    return silent or other


if __name__ == "__main__":
    sys.exit(bool(table(sys.argv[4] if len(sys.argv) > 4 else "") if sys.argv[1] == "list" else draws(int(sys.argv[4]))))
