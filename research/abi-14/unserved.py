#!/usr/bin/env python3
"""Drawn transients of transistors and diodes whose cards no kernel serves, run by two programs: the steps of each, and the volts between them.

    python3 -I research/abi-14/unserved.py <circuit-spice> <the other's> <folder for the decks>

What the corpus, the coverage decks and `judge.py` hold of it is 4 transients in 326, in none of which the charge that was wrong bounded the step: on 31 December 2026 a text's
BSIM4 or BSIM3 without a kernel had its step bounded by the source's charge in place of the drain's, and all 326 were the same. Here 19 of these two models' 120 took other steps and 34 stood over 0.1 mV off, one by 0.37 V at an edge. Eight models, six
kinds of circuit each and ten of a kind. Ends with 1 where a deck takes other steps or stands 0.1 mV apart.
"""
import concurrent.futures
import os
import random
import re
import subprocess
import sys
from array import array

first, second, into = sys.argv[1:4]
r = random.Random(15)
# Per model its n card and what a p card adds, its supply in volts, the shortest gate in micrometres, and how many of ten have junction areas. No kernel of the fifteenth set
# serves any of them: BSIM4 with resistances and no areas, BSIM3 at all, MOS1 without a junction's capacitance, levels 2 and 3 without `nfs` and `xj`, PSP103 without `lov`.
MOS = {
    "b4": ("level=14 version=4.8 toxe=2n vth0={v}0.35 u0={u:.3g} vsat=1e5 cgso=0.25n cgdo=0.25n rdsmod=1 rsh=5", 0.03, 0.01, 1.2, 0.1, 0),
    "b3": ("level=8 version=3.3 tox=4n vth0={v}0.4 u0={u:.3g} cgso=0.3n cgdo=0.3n cj=1m cjsw=0.2n", 400, 130, 2.5, 0.25, 7),
    "mos1": ("level=1 vto={v}0.8 kp={u:.3g} gamma=0.4 phi=0.65 lambda=0.03 tox=20n cgso=0.3n cgdo=0.3n cgbo=0.2n", 1e-4, 4e-5, 5, 1, 0),
    "mos2": ("level=2 vto={v}0.8 uo={u:.3g} nsub=1e16 tox=20n vmax=5e4 rsh=30 cgso=0.3n cgdo=0.3n cj=0.2m cjsw=0.3n", 600, 220, 5, 1, 7),
    "mos3": ("level=3 vto={v}0.8 uo={u:.3g} nsub=1e16 tox=20n vmax=1.5e5 theta=0.05 eta=0.05 kappa=0.5 cgso=0.3n cgdo=0.3n cj=0.2m cjsw=0.3n", 600, 220, 5, 1, 7),
    "psp103": ("psp103va type={v}1", 0, 0, 1.2, 0.1, 0),
}
# Without `rs`, or without a charge. None has a transit time and no `cjo`: three such in a row share a reverse voltage by rounding alone, and one resistor 1e-15 off moved VerA's own answer by 1.9 V.
DIODES = ("is=1e-14 cjo=2p tt=1n", "is=1e-12 n=1.2 cjo=5p vj=0.7 m=0.4", "is=1e-14 rs=5", "is=1e-10 n=1.5 cjo=3p tt=5n")
BIPOLARS = ("is=1e-16 bf=100 vaf=50 ikf=5m nk=0.7 rb=50 rc=10 re=1 cje=1p cjc=0.5p tf=20p", "is=1e-15 bf=80 vaf=60 cje=0.5p cjc=0.4p tf=50p nk=0.6 ikf=10m")


def transistor(m, k, d, g, s, b, t, w, l, area):
    areas = f" ad={w * 0.4:.3g}p as={w * 0.4:.3g}p pd={2 * w + 0.8:.3g}u ps={2 * w + 0.8:.3g}u" if area else ""
    return f"m{k} {d} {g} {s} {b} {t} w={w:.3g}u l={l:.3g}u{areas}{' nrd=1 nrs=1' if m in ('b4', 'mos2') and area else ''}\n"


def capacitor(n, least=0):
    return f"c{n} {n} 0 {10 ** r.uniform(least, least + 2):.3g}f\n"


def of_mos(kind, m, k):
    """A circuit of ten at most: a chain of inverters, two pass gates, a NAND, a follower, a cascode, a pump."""
    card, electrons, holes, vdd, least, of_ten = MOS[m]
    area = of_ten > 0 and r.random() < of_ten / 10

    def f(i, d, g, s, b, t, w):
        return transistor(m, i, d, g, s, b, t, w * r.uniform(0.7, 1.6), least * r.choice([1, 1, 2, 5]), area)

    names = ("", "") if card.startswith("psp") else ("nmos ", "pmos ")
    text = f"{kind} {m} {k}\n.model n {names[0]}{card.format(v='', u=electrons)}\n.model p {names[1]}{card.format(v='-', u=holes)}\nvdd vdd 0 {vdd}\n"
    slow = 1 if vdd < 5 else 10
    edge, period = 10 ** r.uniform(-11.3, -9.3) * slow, 10 ** r.uniform(-9, -7.7) * slow
    end, pulse = 2 * period, f"pulse(0 {vdd} {period * 0.1:.3g} {edge:.3g} {edge:.3g} {period * 0.4:.3g} {period:.3g})"
    if kind == "chain":
        text += f"vi a0 0 {pulse}\n"
        for i in range(r.randint(3, 7)):
            text += f(f"n{i}", f"a{i + 1}", f"a{i}", "0", "0", "n", 1) + f(f"p{i}", f"a{i + 1}", f"a{i}", "vdd", "vdd", "p", 2) + capacitor(f"a{i + 1}")
    if kind == "pass":
        text += f"vi a 0 {pulse}\nvg g 0 {vdd}\nr1 a b 1k\n" + f(1, "b", "g", "c", "0", "n", 2) + capacitor("c") + f(2, "c", "g", "d", "0", "n", 2) + capacitor("d")
    if kind == "nand":
        text += f"va a 0 {pulse}\nvb b 0 {vdd}\n" + f(1, "o", "a", "m", "0", "n", 2) + f(2, "m", "b", "0", "0", "n", 2)
        text += f(3, "o", "a", "vdd", "vdd", "p", 2) + f(4, "o", "b", "vdd", "vdd", "p", 2) + capacitor("o")
    if kind == "source":
        text += f"vi a 0 {pulse}\n" + f(1, "vdd", "a", "o", "0", "n", 5) + f"r1 o 0 {10 ** r.uniform(3, 4.5):.3g}\n" + capacitor("o")
    if kind == "casc":
        text += f"vi a 0 {vdd * 0.45} sin({vdd * 0.45} {vdd * 0.2} {1 / period:.4g})\nvb b 0 {vdd * 0.8}\nr1 vdd o 5k\n"
        text += f(1, "o", "b", "m", "0", "n", 3) + f(2, "m", "a", "0", "0", "n", 3) + capacitor("o")
    if kind == "charge":
        text += f"vi a 0 {pulse}\n" + f(1, "a", "a", "b", "0", "n", 3) + capacitor("b")
        text += f"c9 b k 20f\nvk k 0 pulse(0 {vdd} 0 {edge:.3g} {edge:.3g} {period * 0.2:.3g} {period * 0.4:.3g})\n" + f(2, "b", "b", "c", "0", "n", 3) + capacitor("c")
    return text + f".tran {end / 200:.3g} {end:.3g}\n.end\n"


def of_diodes(kind, m, k):
    """A rectifier, a clamp, a bridge, a multiplier, a coil let go into a diode, a string that is switched."""
    period = 10 ** r.uniform(-8, -5.5)
    text = f"{kind} {m} {k}\n.model dm d {r.choice(DIODES)}\n"
    sine, farads = f"sin(0 {r.choice([2, 5, 12])} {1 / period:.4g})", period * 10 ** r.uniform(-4, -2)
    end = 3 * period
    if kind == "rectifier":
        text += f"v1 a 0 {sine}\nr0 a b 10\nd1 b o dm\nc1 o 0 {farads:.3g}\nr1 o 0 5k\n"
    if kind == "clamp":
        text += f"v1 a 0 {sine}\nc1 a o {farads:.3g}\nd1 0 o dm\nr1 o 0 20k\n"
    if kind == "bridge":
        text += f"v1 a b {sine}\nrg b 0 1meg\nd1 a p dm\nd2 b p dm\nd3 n a dm\nd4 n b dm\nr1 p n 2k\nc1 p n {farads:.3g}\nrn n 0 1k\n"
    if kind == "multiplier":
        text += f"v1 a 0 {sine}\n" + "".join(f"d{i} n{i} n{i + 1} dm {r.uniform(0.7, 1.6):.3g}\nc{i} n{i + 1} {'a' if i % 2 else '0'} {farads / 10:.3g}\n" for i in range(r.randint(3, 6))) + "rn n0 0 10\nrl n3 0 1meg\n"
    if kind == "coil":
        text += f"v1 a 0 pulse(0 5 0 {period / 100:.3g} {period / 100:.3g} {period * 0.4:.3g} {period:.3g})\nr1 a b 50\nl1 b c {period * 100:.3g}\nr2 c 0 500\nd1 0 b dm\nd2 c v dm\nv2 v 0 3\n"
    if kind == "string":
        text += f"v1 a 0 pulse(-2 5 0 {period / 200:.3g} {period / 200:.3g} {period * 0.4:.3g} {period:.3g})\nr1 a n0 1k\n" + "".join(f"d{i} n{i} n{i + 1} dm\n" for i in range(3)) + "r2 n3 0 100\n"
    return text + f".tran {end / 300:.3g} {end:.3g}\n.end\n"


def of_bipolars(kind, m, k):
    """An amplifier, a follower, a pair, a Darlington, a chain of inverters, a Schmitt trigger."""
    period = 10 ** r.uniform(-8.3, -6.5)
    text = f"{kind} {m} {k}\n.model q npn {r.choice(BIPOLARS)}\nvcc vcc 0 5\n"
    edge, end = period / 10 ** r.uniform(1.3, 2.5), 2 * period
    pulse = f"pulse(0 {{}} {period * 0.1:.3g} {edge:.3g} {edge:.3g} {period * 0.4:.3g} {period:.3g})"
    warm = r.choice(["", "", " temp=60"])
    if kind == "amplifier":
        text += f"v1 a 0 sin(0 20m {1 / period:.4g})\nc1 a b 1u\nr1 vcc b 47k\nr2 b 0 10k\nrc vcc o 2k\nre e 0 500\nq1 o b e q{warm}\n" + capacitor("o", 2)
    if kind == "follower":
        text += f"v1 a 0 {pulse.format(4)}\nr1 a b 1k\nq1 vcc b o q{warm}\nr2 o 0 1k\n" + capacitor("o", 2)
    if kind == "pair":
        text += f"v1 a 0 sin(2.5 0.2 {1 / period:.4g})\nv2 b 0 2.5\nrc x vcc 2k\nrd y vcc 2k\nq1 x a e q{warm}\nq2 y b e q\nre e 0 1.5k\n" + capacitor("x", 1) + capacitor("y", 1)
    if kind == "darlington":
        text += f"v1 a 0 {pulse.format(5)}\nr1 a b 10k\nq1 vcc b c q\nq2 vcc c o q{warm} \nr3 c o 5k\nr2 o 0 200\n" + capacitor("o", 3)
    if kind == "inverters":
        text += f"v1 n0 0 {pulse.format(5)}\n" + "".join(f"rb{i} n{i} b{i} 5k\nq{i} n{i + 1} b{i} 0 q{warm}\nrc{i} vcc n{i + 1} 1k\n" + capacitor(f"n{i + 1}", 1) for i in range(r.randint(2, 4)))
    if kind == "schmitt":
        text += f"v1 a 0 {pulse.format(4)}\nr1 a b 1k\nq1 x b e q{warm}\nq2 o y e q\nr2 vcc x 2k\nr3 x y 2k\nr4 y 0 5k\nr5 vcc o 1k\nre e 0 300\n" + capacitor("o", 1)
    return text + f".tran {end / 300:.3g} {end:.3g}\n.end\n"


DRAWN = [(m, of_mos, ("chain", "pass", "nand", "source", "casc", "charge")) for m in MOS]
DRAWN += [("diode", of_diodes, ("rectifier", "clamp", "bridge", "multiplier", "coil", "string")), ("gummel_poon", of_bipolars, ("amplifier", "follower", "pair", "darlington", "inverters", "schmitt"))]


def run(program, deck, tag):
    raw = f"{deck}.{tag}.raw"
    done = subprocess.run([program, deck, "out=" + raw, "format=raw", "threads=1"], capture_output=True, text=True)
    if done.returncode:
        sys.exit(f"{deck}: {done.stdout[-300:]}{done.stderr[-300:]}")
    head, _, data = open(raw, "rb").read().partition(b"Binary:\n")
    head = head.decode()
    os.remove(raw)
    points, width = (int(re.search(rf"No\. {word}: *(\d+)", head)[1]) for word in ("Points", "Variables"))
    names = [line.split()[1].lower() for line in head.split("Variables:\n")[1].strip().split("\n")]
    return points, width, names, array("d", data[: 8 * points * width])


def apart(a, b):
    """The largest volts between the points of `a` and the lines through those of `b`."""
    points, width, names, x = a
    many, _, _, y = b
    columns, k, far = [i for i, name in enumerate(names) if name.startswith("v(")], 0, 0.0
    for p in range(points):
        t = x[p * width]
        while k + 2 < many and y[(k + 1) * width] < t:
            k += 1
        t0, t1 = y[k * width], y[(k + 1) * width]
        w = (t - t0) / (t1 - t0) if t1 > t0 else 0
        far = max([far, *(abs(x[p * width + c] - (y[k * width + c] + w * (y[(k + 1) * width + c] - y[k * width + c]))) for c in columns)])
    return far


def one(deck):
    a, b = run(first, deck, "a"), run(second, deck, "b")
    return deck, a[0], b[0], apart(b, a)


os.makedirs(into, exist_ok=True)
decks = []
for m, draw, kinds in DRAWN:
    for kind in kinds:
        for k in range(10):
            decks.append(f"{into}/{m}-{kind}{k}.cir")
            open(decks[-1], "w").write(draw(kind, m, k))
with concurrent.futures.ThreadPoolExecutor(8) as pool:
    found = list(pool.map(one, decks))
wrong = [one for one in found if one[1] != one[2] or one[3] > 1e-4]
for deck, a, b, far in wrong:
    print(f"{os.path.basename(deck)}: {a} and {b} points, {1e3 * far:.3f} mV apart")
for m, _, _ in DRAWN:
    own = [one for one in found if os.path.basename(one[0]).startswith(m + "-")]
    print(f"{m}: {len(own)} decks, {sum(one[1] != one[2] for one in own)} with other steps, at most {1e3 * max(one[3] for one in own):.4f} mV apart")
print(f"{len(found)} decks, {len(wrong)} not the same, at most {1e3 * max(one[3] for one in found):.4f} mV apart")
sys.exit(bool(wrong))
