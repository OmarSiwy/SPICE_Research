#!/usr/bin/env python3
"""Circuits of BSIM4 alone that no rule of replay was looked at on (KILL.md, 10): fresh.py <ring_100.txt of research/kinds> <sky_1k.txt of sky130-decks> <into>
The first deck gives the bench's two cards, the second SkyWater's two, whose transistors have three nodes inside. `u`: every transistor a width of its own, up to 30% off, in a card of its own; `a`: alike.
Kinds: amplifier, low supply, resonator, ring, wires, sampler, memory, pump, logic. Writes a deck a circuit and `kinds.tsv`."""
import os
import random
import re
import sys

BENCH, SKY = (open(path).read() for path in sys.argv[1:3])
MADE = []


class Deck:
    """A circuit as the driver of research/vs-ngspice reads it."""

    def __init__(self, name, kind, family, unlike, supply=None):
        self.name, self.kind, self.family, self.unlike = name, kind, family, unlike
        self.dice = random.Random(name)
        self.supply = supply or (1.2 if family == "bench" else 1.8)
        self.lines, self.cards, self.nodes, self.count = [f"vdc vdd 0 {self.supply}"], {}, {"vdd": None}, 0
        text = BENCH if family == "bench" else SKY
        found = [re.search(r"parameters (.*)$", line)[1] for line in re.findall(r"(?m)^card .*$", text)]
        self.words = {("p" if re.search(r"\btype=-1", words) else "n"): words for words in found}

    def note(self, *names):
        for name in names:
            if name != "0":
                self.nodes.setdefault(name)

    def mos(self, sign, d, g, s, b=None, w=1.0):
        """`w` in units of the family's n channel: 0.4 um of the bench's cards, 1 um of SkyWater's."""
        width = w * (0.4e-6 if self.family == "bench" else 1e-6) * (self.dice.uniform(0.7, 1.3) if self.unlike else 1)
        key = (sign, f"{width:.6g}")
        self.cards.setdefault(key, [f"{sign}{len(self.cards)}", 0])[1] += 1
        b = b or ("0" if sign == "n" else "vdd")
        self.note(d, g, s, b)
        self.lines.append(f"m {self.cards[key][0]} {d} {g} {s} {b}")
        self.count += 1

    def part(self, head, a, b, value):
        self.note(a, b)
        self.lines.append(f"{head} {a} {b} {value:.6g}")

    def pulse(self, node, delay, width, period, low=0, high=None, edge=2e-11):
        self.note(node)
        self.lines.append(f"vpulse {node} 0 {low} {self.supply if high is None else high} {delay:.6g} {edge:.6g} {edge:.6g} {width:.6g} {period:.6g}")

    def sine(self, node, offset, size, hertz):
        self.note(node)
        self.lines.append(f"vsine {node} 0 {offset} {size} {hertz:.6g} 0 0 0")

    def level(self, node, volts):
        self.note(node)
        self.lines.append(f"vdc {node} 0 {volts}")

    def inverter(self, into, out, w=1.0, load=2e-15):
        self.mos("p", out, into, "vdd", w=2 * w)
        self.mos("n", out, into, "0", w=w)
        if load:
            self.part("c", out, "0", load)

    def wire(self, a, b, sections, ohms, farads):
        """`sections` of resistance and capacitance from `a` to `b`."""
        at = a
        for k in range(sections):
            to = b if k == sections - 1 else f"{a}_{b}_{k}"
            self.part("r", at, to, ohms)
            self.part("c", to, "0", farads)
            at = to

    def gate(self, what, inputs, out):
        n, p = ("s", "p") if what == "nand" else ("p", "s")
        for sign, how, rail in (("n", n, "0"), ("p", p, "vdd")):
            if how == "p":
                for one in inputs:
                    self.mos(sign, out, one, rail, w=2 if sign == "p" else 1)
            else:
                at = out
                for k, one in enumerate(inputs):
                    to = rail if k == len(inputs) - 1 else f"{out}_{sign}{k}"
                    self.mos(sign, at, one, to, w=(4 if sign == "p" else 2))
                    at = to

    def write(self, folder, step, end, watch, more=()):
        held = {line.split()[1] for line in self.lines if line.startswith("v")}
        watched = [n for n in watch if n not in held]
        watched = watched[:: max(1, -(-len(watched) // 48))]
        cards = []
        for (sign, width), (name, count) in self.cards.items():
            w = float(width)
            over, length = (0.25e-6, 1e-7) if self.family == "bench" else (0.265e-6, 1.5e-7)
            cards.append(f"card {name} bsim4va {count} geometry w={w!r} l={length} ad={w * over:.6g} as={w * over:.6g} pd={2 * (w + over):.6g} ps={2 * (w + over):.6g} parameters {self.words[sign]}")
        text = [*(f"node {n}" for n in self.nodes), *cards, *self.lines, *more, f"tran {step:.6g} {end:.6g}", "watch " + " ".join(watched)]
        open(os.path.join(folder, self.name + ".txt"), "w").write("\n".join(text) + "\n")
        MADE.append((self.name, self.kind, self.count, len(self.cards)))


def amplifiers(folder):
    for name, family, unlike, cells, bias, size, hertz in (("followers_u", "bench", True, 260, 0.45, 0.04, 2e8), ("sky_followers_a", "sky", False, 260, 0.8, 0.05, 5e7)):
        d = Deck(name, "amplifier", family, unlike)
        d.sine("in", bias, size, hertz)
        d.level("low", bias * 1.1)
        for k in range(cells):
            d.part("r", "in", f"g{k}", 1e3)
            d.mos("n", f"d{k}", f"g{k}", "0", w=4)
            d.part("r", "vdd", f"d{k}", 8e3 if family == "bench" else 4e3)
            d.mos("n", "vdd", f"d{k}", f"o{k}", w=6)
            d.part("r", f"o{k}", "0", 6e3)
            d.part("c", f"o{k}", "0", 2e-14)
            d.part("r", f"o{k}", "sum", 2e4)
        d.part("c", "sum", "0", 1e-13)
        d.write(folder, 1 / hertz / 100, 4 / hertz, [n for n in d.nodes if n[0] in "do"] + ["sum"])
    for name, family, unlike, bias, size, hertz in (("ota_u", "bench", True, 0.6, 0.05, 1e8), ("sky_ota_u", "sky", True, 0.9, 0.05, 2e7), ("sky_ota_a", "sky", False, 0.9, 0.2, 2e7)):
        d = Deck(name, "amplifier", family, unlike)
        d.sine("in", bias, size, hertz)
        d.level("tail", 0.5 if family == "bench" else 0.8)
        for k in range(104):    # a unity follower of five transistors
            d.mos("n", f"t{k}", "tail", "0", w=6)
            d.mos("n", f"m{k}", "in", f"t{k}", w=6)
            d.mos("n", f"o{k}", f"o{k}", f"t{k}", w=6)
            d.mos("p", f"m{k}", f"m{k}", "vdd", w=6)
            d.mos("p", f"o{k}", f"m{k}", "vdd", w=6)
            d.part("c", f"o{k}", "0", 1e-13)
        d.write(folder, 1 / hertz / 100, 4 / hertz, [n for n in d.nodes if n[0] in "omt" and n != "tail"])
    d = Deck("cascode_a", "amplifier", "bench", False)
    d.sine("in", 0.42, 0.01, 1e8)
    d.level("nb", 0.75)
    d.level("pb", 0.75)
    d.level("pc", 0.45)
    for k in range(130):
        d.part("r", "in", f"g{k}", 500 + 10 * k)
        d.mos("n", f"x{k}", f"g{k}", "0", w=8)
        d.mos("n", f"o{k}", "nb", f"x{k}", w=8)
        d.mos("p", f"o{k}", "pc", f"y{k}", w=16)
        d.mos("p", f"y{k}", "pb", "vdd", w=16)
        d.part("c", f"o{k}", "0", 5e-14)
        d.part("r", f"o{k}", "vdd", 5e4)
        d.part("r", f"o{k}", "0", 5e4)
    d.write(folder, 1e-10, 4e-8, [n for n in d.nodes if n[0] in "oxy"])
    d = Deck("miller_u", "amplifier", "bench", True)
    d.pulse("in", 5e-9, 4e-8, 1e-7, 0.55, 0.65, 1e-9)
    d.level("tail", 0.48)
    for k in range(76):
        d.mos("n", f"t{k}", "tail", "0", w=8)
        d.mos("n", f"m{k}", f"o{k}", f"t{k}", w=8)
        d.mos("n", f"a{k}", "in", f"t{k}", w=8)
        d.mos("p", f"m{k}", f"m{k}", "vdd", w=8)
        d.mos("p", f"a{k}", f"m{k}", "vdd", w=8)
        d.mos("p", f"o{k}", f"a{k}", "vdd", w=32)
        d.mos("n", f"o{k}", "tail", "0", w=16)
        d.part("c", f"a{k}", f"o{k}", 1e-13)
        d.part("c", f"o{k}", "0", 2e-13)
    d.write(folder, 2e-10, 1e-7, [n for n in d.nodes if n[0] in "oam"])
    d = Deck("mirrors_u", "amplifier", "bench", True)
    d.sine("in", 1.0, 0.1, 5e7)
    for k in range(100):    # a reference, two copies, a p mirror and what it feeds
        d.part("r", "in", f"r{k}", 5e4)
        d.mos("n", f"r{k}", f"r{k}", "0", w=4)
        d.mos("n", f"p{k}", f"r{k}", "0", w=8)
        d.mos("p", f"p{k}", f"p{k}", "vdd", w=8)
        d.mos("p", f"o{k}", f"p{k}", "vdd", w=16)
        d.mos("n", f"o{k}", f"r{k}", "0", w=8)
        d.part("r", f"o{k}", "0", 2e4)
        d.part("c", f"o{k}", "0", 2e-14)
    d.write(folder, 2e-10, 8e-8, [n for n in d.nodes if n[0] in "rpo"])


def ring(d, tag, stages, kick, load=2e-15, wired=0):
    for k in range(stages):
        a, b = f"{tag}{k}", f"{tag}{(k + 1) % stages}"
        out = f"{tag}{k}y" if wired else b
        if k == 0:
            d.gate("nand", [a, kick], out)
        else:
            d.inverter(a, out, load=load)
        if wired:
            d.wire(out, b, wired, 200, 1e-15)


def rings(folder):
    for name, family, unlike, stages, count, step, end, wired in (("ring_31_u", "bench", True, 31, 9, 1e-11, 3e-9, 0), ("sky_ring_21_a", "sky", False, 21, 12, 1e-11, 4e-9, 0), ("sky_ring_33_u", "sky", True, 33, 8, 2e-11, 6e-9, 0),
                                                                  ("ring_wires_a", "bench", False, 25, 10, 1e-11, 3e-9, 3), ("ring_fast_a", "bench", False, 5, 50, 5e-12, 1e-9, 0)):
        d = Deck(name, "ring", family, unlike)
        d.pulse("en", 1e-10, 1, 2)
        for r in range(count):
            ring(d, f"r{r}s", stages, "en", load=2e-15 + 2e-16 * r, wired=wired)
        d.write(folder, step, end, [n for n in d.nodes if n[0] == "r"])


def chain(d, stages, sections, ohms, farads, load=1e-15):
    for k in range(stages):
        d.inverter(f"i{k}", f"y{k}", w=1 + k % 3, load=load)
        d.wire(f"y{k}", f"i{k + 1}", sections, ohms, farads)


def wires(folder):
    for name, family, unlike, transistors, sections, ohms, farads, step, end in (
            ("chain_200_u", "bench", True, 200, 4, 100, 1e-15, 1e-11, 6e-9), ("sky_chain_200_a", "sky", False, 200, 4, 100, 1e-15, 1e-11, 4e-9), ("chain_500_a", "bench", False, 500, 3, 60, 8e-16, 1e-11, 9e-9),
            ("chain_500_u", "bench", True, 500, 6, 150, 1e-15, 2e-11, 1.2e-8), ("sky_chain_500_u", "sky", True, 500, 3, 80, 1e-15, 1e-11, 6e-9), ("chain_500_slow", "bench", True, 500, 10, 400, 2e-15, 4e-11, 2.4e-8)):
        d = Deck(name, "wires", family, unlike)
        d.pulse("i0", 1e-10, end / 3, 2 * end / 3)
        chain(d, transistors // 2, sections, ohms, farads)
        d.write(folder, step, end, [n for n in d.nodes if n[0] in "iy" and "_" not in n][: transistors // 2])


def logic_of(d, gates, clocks, end):
    pool = [f"p{k}" for k in range(clocks)]
    for k, node in enumerate(pool):
        d.pulse(node, 1e-11 * (3 + 2 * k), end * (0.05 + 0.03 * k), end * (0.12 + 0.07 * k))
    for g in range(gates):
        near = pool[-40:] if len(pool) > 40 else pool
        what = d.dice.choice(("inv", "nand", "nand", "nor"))
        if what == "inv":
            d.inverter(d.dice.choice(near), f"g{g}")
        else:
            d.gate(what, d.dice.sample(near, 2), f"g{g}")
            d.part("c", f"g{g}", "0", d.dice.uniform(1e-15, 4e-15))
        pool.append(f"g{g}")


def logics(folder):
    for name, family, unlike, gates, step, end in (("logic_170_u", "bench", True, 170, 1e-11, 5e-9), ("logic_300_a", "bench", False, 300, 1e-11, 6e-9), ("sky_logic_170_u", "sky", True, 170, 1e-11, 4e-9), ("sky_logic_200_a", "sky", False, 200, 2e-11, 5e-9),
                                                   ("logic_340_rests", "bench", True, 340, 2e-11, 1.2e-8)):
        d = Deck(name, "logic", family, unlike)
        logic_of(d, gates, 3 if "rests" in name else 7, end if "rests" not in name else 4 * end)
        d.write(folder, step, end, [n for n in d.nodes if n[0] == "g" and "_" not in n])


def low_supplies(folder):
    d = Deck("low_ring_0v5_u", "low supply", "bench", True, 0.5)
    d.pulse("en", 1e-10, 1, 2)
    for r in range(45):
        ring(d, f"r{r}s", 5, "en", load=1e-15)
    d.write(folder, 1e-8, 5e-6, [n for n in d.nodes if n[0] == "r"])
    d = Deck("low_ring_0v65_a", "low supply", "bench", False, 0.65)
    d.pulse("en", 1e-10, 1, 2)
    for r in range(15):
        ring(d, f"r{r}s", 17, "en", load=(1 + r) * 4e-16)
    d.write(folder, 1e-10, 4e-8, [n for n in d.nodes if n[0] == "r"])
    d = Deck("low_logic_0v6_u", "low supply", "bench", True, 0.6)
    logic_of(d, 180, 6, 2e-6)
    d.write(folder, 4e-9, 2e-6, [n for n in d.nodes if n[0] == "g" and "_" not in n])
    d = Deck("low_logic_0v7_a", "low supply", "bench", False, 0.7)
    logic_of(d, 220, 8, 6e-7)
    d.write(folder, 1e-9, 6e-7, [n for n in d.nodes if n[0] == "g" and "_" not in n])
    d = Deck("low_sky_logic_0v7_u", "low supply", "sky", True, 0.7)
    logic_of(d, 160, 6, 2e-6)
    d.write(folder, 5e-9, 2e-6, [n for n in d.nodes if n[0] == "g" and "_" not in n])
    d = Deck("low_chain_0v7_u", "low supply", "bench", True, 0.7)
    d.pulse("i0", 2e-9, 6e-7, 1.2e-6)
    chain(d, 250, 3, 100, 1e-15)
    d.write(folder, 3e-9, 2.4e-6, [f"i{k}" for k in range(1, 251)])
    d = Deck("low_amplifiers_0v6_u", "low supply", "bench", True, 0.6)
    d.sine("in", 0.3, 0.02, 1e7)
    for k in range(250):
        d.mos("n", f"o{k}", "in", "0", w=4)
        d.mos("p", f"o{k}", f"o{k}", "vdd", w=4)
        d.part("c", f"o{k}", "0", 1e-14)
    d.write(folder, 1e-9, 4e-7, [f"o{k}" for k in range(250)])


def resonators(folder):
    for name, family, unlike, henries, farads, step, end in (("lc_pairs_u", "bench", True, 2e-9, 2e-13, 2e-12, 1.2e-9), ("sky_lc_pairs_a", "sky", False, 5e-9, 4e-13, 4e-12, 3e-9)):
        d = Deck(name, "resonator", family, unlike)
        d.pulse("kick", 5e-11, 1, 2)
        for k in range(130):
            a, b = f"a{k}", f"b{k}"
            d.part("l", "vdd", a, henries * (1 + 0.002 * k))
            d.part("l", "vdd", b, henries * (1 + 0.002 * k))
            d.part("r", a, b, 3e3)
            d.part("c", a, "0", farads)
            d.part("c", b, "0", farads)
            d.part("c", "kick", a, 1e-15)
            for _ in range(2):
                d.mos("n", a, b, f"t{k}", w=10)
                d.mos("n", b, a, f"t{k}", w=10)
            d.part("r", f"t{k}", "0", 300)
        d.write(folder, step, end, [n for n in d.nodes if n[0] in "abt"])
    for name, family, bias in (("tuned_amplifiers_u", "bench", 0.6), ("sky_tuned_amplifiers_u", "sky", 0.8)):
        d = Deck(name, "resonator", family, True)
        d.sine("in", bias, 0.05, 1e9)
        for k in range(500):
            d.mos("n", f"o{k}", "in", "0", w=5)
            d.part("l", "vdd", f"o{k}", 5e-9)
            d.part("c", f"o{k}", "0", 5e-12 * (1 + 0.0004 * k))
            d.part("r", "vdd", f"o{k}", 2e3)
        d.write(folder, 1e-11, 1e-8, [f"o{k}" for k in range(500)])
    d = Deck("logic_behind_bond_wires_a", "resonator", "bench", False)
    logic_of(d, 180, 7, 6e-9)
    d.lines = [line.replace("vdc vdd 0", "vdc pad 0") for line in d.lines]
    d.note("pad", "far")
    d.lines += ["l pad far 1e-09", "r far vdd 0.5", "c vdd 0 2e-12"]
    d.write(folder, 1e-11, 6e-9, ["vdd"] + [n for n in d.nodes if n[0] == "g" and "_" not in n])


def samplers(folder):
    for name, family, unlike, cells, hertz in (("track_hold_u", "bench", True, 100, 1e8), ("sky_track_hold_a", "sky", False, 100, 5e7)):
        d = Deck(name, "sampler", family, unlike)
        d.sine("in", d.supply / 2, d.supply / 4, hertz)
        d.pulse("ck", 1e-9, 0.45 / hertz / 4, 1 / hertz / 4, edge=5e-11)
        d.pulse("cn", 1e-9, 0.45 / hertz / 4, 1 / hertz / 4, low=d.supply, high=0, edge=5e-11)
        for k in range(cells):
            d.part("r", "in", f"x{k}", 200 + 5 * k)
            d.mos("n", f"h{k}", "ck", f"x{k}", w=4)
            d.mos("p", f"h{k}", "cn", f"x{k}", w=8)
            d.part("c", f"h{k}", "0", 5e-14)
            d.mos("n", "vdd", f"h{k}", f"o{k}", w=6)
            d.mos("n", f"o{k}", "vdd", "0", w=0.5)
            d.mos("n", f"h{k}", "cn", f"h{k}", w=2)
            d.part("c", f"o{k}", "0", 1e-14)
        d.write(folder, 1 / hertz / 400, 2 / hertz, [n for n in d.nodes if n[0] in "ho"])


def memories(folder):
    for name, family, unlike, rows, columns in (("sram_u", "bench", True, 6, 16), ("sky_sram_a", "sky", False, 6, 16)):
        d = Deck(name, "memory", family, unlike)
        slow = 1 if family == "bench" else 2
        more = []
        for r in range(rows):
            d.pulse(f"wl{r}", slow * (1e-10 + 3e-10 * r), slow * 2e-10, 1)
        for c in range(columns):
            bit = c % 2
            for side, high in (("bl", bit), ("br", 1 - bit)):
                d.pulse(f"{side}{c}d", slow * 9e-10, slow * 4e-9, 1, low=d.supply if high else 0, high=0 if high else d.supply)
                d.part("r", f"{side}{c}d", f"{side}{c}", 500)
                d.part("c", f"{side}{c}", "0", 1e-14)
            for r in range(rows):
                q, n = f"q{r}_{c}", f"qb{r}_{c}"
                d.inverter(q, n, load=5e-16)
                d.inverter(n, q, load=5e-16)
                d.mos("n", f"bl{c}", f"wl{r}", q, w=1.5)
                d.mos("n", f"br{c}", f"wl{r}", n, w=1.5)
                state = d.dice.random() < 0.5
                more += [f"nodeset {q} {d.supply if state else 0.0}", f"nodeset {n} {0.0 if state else d.supply}"]
        d.write(folder, slow * 1e-11, slow * 2.2e-9, [n for n in d.nodes if n[0] == "q"], more)
    for name, family, unlike, slow in (("latches_u", "bench", True, 1), ("sky_latches_a", "sky", False, 2)):
        d = Deck(name, "memory", family, unlike)    # clocked latches, a shift register in 25 lanes of five
        d.pulse("ck", slow * 2e-10, slow * 3e-10, slow * 7e-10)
        d.pulse("cn", slow * 2e-10, slow * 3e-10, slow * 7e-10, low=d.supply, high=0)
        for lane in range(25):
            d.pulse(f"in{lane}", slow * (1e-10 + 2e-11 * lane), slow * 8e-10, slow * 1.7e-9)
            at = f"in{lane}"
            for k in range(5):
                x, y, z = f"x{lane}_{k}", f"y{lane}_{k}", f"z{lane}_{k}"
                on, off = ("ck", "cn") if k % 2 else ("cn", "ck")
                d.mos("n", at, on, x, w=2)
                d.mos("p", at, off, x, w=4)
                d.inverter(x, y)
                d.inverter(y, z, w=0.5, load=5e-16)
                d.part("r", z, x, 2e4)
                at = y
        d.write(folder, slow * 1e-11, slow * 4e-9, [n for n in d.nodes if n[0] in "xy"])


def pumps(folder):
    d = Deck("diode_pumps_u", "pump", "bench", True)
    d.pulse("ca", 1e-9, 4.8e-9, 1e-8, edge=1e-10)
    d.pulse("cb", 1e-9, 4.8e-9, 1e-8, low=1.2, high=0, edge=1e-10)
    for k in range(100):
        at = "vdd"
        for s in range(5):
            to = f"s{k}_{s}"
            d.mos("n", at, at, to, w=6)
            d.part("c", "ca" if s % 2 == 0 else "cb", to, 5e-14) if s < 4 else d.part("c", to, "0", 1e-13)
            at = to
        d.part("r", at, "0", 2e5)
    d.write(folder, 1e-10, 6e-8, [n for n in d.nodes if n[0] == "s"])
    d = Deck("sky_cross_pumps_a", "pump", "sky", False)
    d.pulse("ca", 1e-9, 9e-9, 2e-8, edge=2e-10)
    d.pulse("cb", 1e-9, 9e-9, 2e-8, low=1.8, high=0, edge=2e-10)
    for k in range(130):
        a, b, o = f"a{k}", f"b{k}", f"o{k}"
        d.mos("n", "vdd", b, a, w=5)
        d.mos("n", "vdd", a, b, w=5)
        d.mos("p", o, b, a, o, w=10)
        d.mos("p", o, a, b, o, w=10)
        d.part("c", "ca", a, 2e-13)
        d.part("c", "cb", b, 2e-13)
        d.part("c", o, "0", 5e-13)
        d.part("r", o, "0", 5e4)
    d.write(folder, 2e-10, 8e-8, [n for n in d.nodes if n[0] in "abo"])


into = sys.argv[3]
os.makedirs(into, exist_ok=True)
for make in (amplifiers, low_supplies, resonators, rings, wires, samplers, memories, pumps, logics):
    make(into)
with open(os.path.join(into, "kinds.tsv"), "w") as file:
    for row in MADE:
        print(*row, sep="\t", file=file)
print(len(MADE), "circuits,", sum(row[3] > 20 for row in MADE), "of unlike widths,", sum(row[2] >= 500 for row in MADE), "of 500 transistors and more")
