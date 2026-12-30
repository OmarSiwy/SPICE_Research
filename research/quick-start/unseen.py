#!/usr/bin/env python3
"""Circuits nobody has looked at (KILL.md, 3 and 7): unseen.py <asap7 chain> <coverage ring_1k.tran.txt> <sky_1k.txt> <into> [seed=<n>] [cells=named|bare]
With `cells` the four kinds of cells alone, hung into random logic that drives them and that they drive, so that by their gates' leaks all is one component:
every cell has a nodeset on both of its nodes (`named`), or none has one (`bare`). Without it:
Sixteen kinds, each drawn once for every family of transistors by `random.Random("<seed> <kind> <family>")`: sizes, supply, wiring and levels are the dice's.
Families: ASAP7's FinFETs (regular threshold, 20 to 40 nm, -40 to 125 degrees), PSP103's defaults, BSIM4 with and without tunnelling, SkyWater's 1.8 V pair.
Every deck asks for its operating point alone."""
import os
import random
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
chain, ring, sky, into = sys.argv[1:5]
SEED = next((w[5:] for w in sys.argv[5:] if w.startswith("seed=")), "1")
CELLS = next((w[6:] for w in sys.argv[5:] if w.startswith("cells=")), None)


def words(path, model, sign):
    for line in open(path):
        if line.startswith("card") and f" {model} " in line and (("type=-1" in line) == (sign == "p")):
            return re.sub(r"^card \S+ \S+ \d+ ", "", line.strip())


TUNNEL = {"n": " igcmod=1.0 igbmod=1.0 pigcd=1.0 aigc=0.012 bigc=0.0028 cigc=0.002 aigsd=0.012 bigsd=0.0028 cigsd=0.002", "p": " igcmod=1.0 igbmod=1.0 pigcd=1.0"}
FAMILIES = {"finfet": (0.45, 0.8), "psp103": (0.9, 1.3), "bsim4": (0.8, 1.3), "tunnel": (0.8, 1.3), "sky": (1.2, 1.9)}


class Deck:
    def __init__(self, kind, family):
        self.dice = random.Random(f"{SEED} {kind} {family}")
        self.kind, self.family = kind, family
        self.top = round(self.dice.uniform(*FAMILIES[family]), 3)
        self.nodes, self.lines, self.count = {}, [], {"n": 0, "p": 0}
        self.vdc("vdd", self.top)

    def note(self, *names):
        for name in names:
            if name != "0":
                self.nodes.setdefault(name)

    def vdc(self, node, volts):
        self.note(node)
        self.lines.append(f"vdc {node} 0 {volts!r}")

    def r(self, a, b, ohms):
        self.note(a, b)
        self.lines.append(f"r {a} {b} {ohms!r}")

    def hold(self, node, volts):
        self.lines.append(f"nodeset {node} {volts!r}")

    def mos(self, sign, d, g, s, many=1, body=None):
        body = body or ("0" if sign == "n" else "vdd")
        self.note(d, g, s, body)
        self.count[sign] += 1
        self.lines.append(f"x {sign} {float(many)} {d} {g} {s} {body}" + (" 0" if self.family == "finfet" else ""))

    def inv(self, a, y, n=1, p=2, vdd="vdd"):
        self.mos("n", y, a, "0", n)
        self.mos("p", y, a, vdd, p)

    def gate(self, how, inputs, y, vdd="vdd"):
        """`nand`: the n in series, the p side by side; `nor` the other way."""
        for sign, rail, series in (("n", "0", how == "nand"), ("p", vdd, how == "nor")):
            at = y
            for k, one in enumerate(inputs):
                to = rail if not series or k == len(inputs) - 1 else f"{y}_{sign}{k}"
                self.mos(sign, at if series else y, one, to, 2)
                at = to

    def pick(self, low, high):
        return self.dice.randint(low, high)

    def rail(self):
        return self.dice.choice((0.0, self.top))

    def write(self):
        cards = []
        for sign, count in self.count.items():
            if not count:
                continue
            if self.family == "finfet":
                text = words(chain, "bsimcmg", sign)
                kelvin, length = self.dice.choice((233.15, 300.15, 398.15)), self.dice.choice((2e-8, 2e-8, 3e-8, 4e-8))
                text = re.sub(r"\bl=\S+", f"l={length!r}", re.sub(r" \$temperature=\S+", "", text)) + f" $temperature={kelvin}"
                cards.append(f"card {sign} bsimcmg {count} {text}")
            elif self.family == "psp103":
                cards.append(f"card {sign} psp103 {count} geometry l=1e-07 w=4e-07 parameters type={'-' if sign == 'p' else ''}1.0")
            else:
                cards.append(f"card {sign} bsim4va {count} " + words(sky if self.family == "sky" else ring, "bsim4va", sign) + (TUNNEL[sign] if self.family == "tunnel" else ""))
        name = f"{self.kind}_{self.family}" + (f"_{CELLS}" if CELLS else "")
        open(os.path.join(into, name + ".txt"), "w").write("\n".join([*(f"node {n}" for n in self.nodes), *cards, *self.lines, "op"]) + "\n")
        print(name, sum(self.count.values()), "transistors", len(self.nodes), "nodes", self.top, "V")


def logic(d, wired=False, vdd=None):
    ready = []
    for k in range(d.pick(3, 9)):
        d.vdc(f"i{k}", d.rail())
        ready.append(f"i{k}")
    for k in range(d.pick(60, 500)):
        inputs = d.dice.sample(ready[-60:], min(len(ready), d.dice.choice((1, 1, 2, 2, 2, 3))))
        if wired:
            for j, one in enumerate(inputs):
                d.r(one, f"w{k}_{j}", d.dice.uniform(50, 3000))
            inputs = [f"w{k}_{j}" for j in range(len(inputs))]
        rail = vdd(k) if vdd else "vdd"
        if len(inputs) == 1:
            d.inv(inputs[0], f"g{k}", d.pick(1, 3), d.pick(1, 5), rail)
        else:
            d.gate(d.dice.choice(("nand", "nor")), inputs, f"g{k}", rail)
        ready.append(f"g{k}")


def wires(d):
    logic(d, wired=True)


def mesh(d):
    n = d.pick(5, 12)
    ohms = d.dice.uniform(0.2, 5)
    for i in range(n):
        for j in range(n):
            for a, b in ((i + 1, j), (i, j + 1)):
                if a < n and b < n:
                    d.r(f"p{i}_{j}", f"p{a}_{b}", ohms)
    for i, j in ((0, 0), (n - 1, n - 1)):
        d.r("vdd", f"p{i}_{j}", ohms)
    logic(d, vdd=lambda k: f"p{d.pick(0, n - 1)}_{d.pick(0, n - 1)}")


def shared(d):
    """Everything on one supply behind a resistor, some of it biased between the rails."""
    d.r("vdd", "rail", d.dice.uniform(100, 5000))
    d.vdc("mid", round(d.top * d.dice.uniform(0.35, 0.65), 3))
    logic(d, vdd=lambda k: "rail")
    for k in range(d.pick(2, 12)):
        d.inv("mid", f"m{k}", 1, 2, "rail")
        d.inv(f"m{k}", f"n{k}", 1, 2, "rail")


def chain_mid(d):
    d.vdc("in", round(d.top * d.dice.uniform(0.3, 0.7), 4))
    at = "in"
    for k in range(d.pick(70, 700)):
        d.inv(at, f"s{k}", 1, d.pick(1, 3))
        at = f"s{k}"


def passes(d):
    """Trees of transmission gates between inverters."""
    for k in range(6):
        d.vdc(f"c{k}", d.rail())
        d.inv(f"c{k}", f"cb{k}")
    ready = ["vdd", "0", "c0", "c1"]
    for k in range(d.pick(20, 120)):
        s = d.pick(0, 5)
        for on, off, one in ((f"c{s}", f"cb{s}", d.dice.choice(ready)), (f"cb{s}", f"c{s}", d.dice.choice(ready))):
            d.mos("n", f"t{k}", on, one)
            d.mos("p", f"t{k}", off, one, 2)
        d.inv(f"t{k}", f"y{k}")
        ready = (ready + [f"y{k}"] + ([f"t{k}"] if d.dice.random() < 0.3 else []))[-30:]


def latches(d):
    """Clocked latches, the clock either way, half of them given a side."""
    d.vdc("ck", d.rail())
    d.inv("ck", "ckb")
    data = ["ck", "ckb"]
    for k in range(d.pick(15, 90)):
        one = d.dice.choice(data)
        on, off = d.dice.choice((("ck", "ckb"), ("ckb", "ck")))
        d.mos("n", f"q{k}", on, one)
        d.mos("p", f"q{k}", off, one, 2)
        d.inv(f"q{k}", f"qb{k}")
        d.inv(f"qb{k}", f"f{k}")
        d.mos("n", f"q{k}", off, f"f{k}")
        d.mos("p", f"q{k}", on, f"f{k}")
        if d.dice.random() < 0.5:
            high = d.dice.random() < 0.5
            d.hold(f"q{k}", d.top if high else 0.0)
            d.hold(f"qb{k}", 0.0 if high else d.top)
        data = (data + [f"qb{k}"])[-12:]


def memory(d):
    rows, columns = d.pick(4, 40), d.pick(2, 12)
    open_row = d.dice.choice((None, d.pick(0, rows - 1)))
    for r in range(rows):
        d.vdc(f"wl{r}", d.top if r == open_row else 0.0)
    for c in range(columns):
        for bl in (f"bl{c}", f"bb{c}"):
            d.mos("p", bl, "0", "vdd", 2)
        for r in range(rows):
            q, b = f"q{r}_{c}", f"qb{r}_{c}"
            for a, y in ((b, q), (q, b)):
                d.inv(a, y, 3, 1)
            d.mos("n", f"bl{c}", f"wl{r}", q, 1)
            d.mos("n", f"bb{c}", f"wl{r}", b, 1)
            high = d.dice.random() < 0.5
            d.hold(q, d.top if high else 0.0)
            d.hold(b, 0.0 if high else d.top)


def schmitt(d):
    """CMOS Schmitt triggers one behind another, their inputs anywhere between the rails."""
    for k in range(d.pick(5, 40)):
        d.vdc(f"a{k}", round(d.top * d.dice.uniform(0, 1), 4))
        for j in range(3):
            a, y = (f"a{k}" if j == 0 else f"y{k}_{j - 1}"), f"y{k}_{j}"
            d.mos("n", y, a, f"{y}n", 2)
            d.mos("n", f"{y}n", a, "0", 2)
            d.mos("p", y, a, f"{y}p", 4)
            d.mos("p", f"{y}p", a, "vdd", 4)
            d.mos("n", "vdd", y, f"{y}n", d.pick(1, 4))
            d.mos("p", "0", y, f"{y}p", d.pick(1, 8))


def rings(d):
    for r in range(d.pick(1, 12)):
        n = 2 * d.pick(1, 45) + 1
        d.vdc(f"en{r}", d.top)
        d.gate("nand", [f"en{r}", f"r{r}_{n - 1}"], f"r{r}_0")
        for k in range(1, n):
            d.inv(f"r{r}_{k - 1}", f"r{r}_{k}", d.pick(1, 2), d.pick(1, 4))


def starved(d):
    """Rings whose stages hang on current sources from one bias."""
    d.r("vdd", "bn", d.dice.uniform(5e3, 5e4))
    d.mos("n", "bn", "bn", "0", 2)
    d.mos("n", "bp", "bn", "0", 2)
    d.mos("p", "bp", "bp", "vdd", 4)
    n = 2 * d.pick(2, 30) + 1
    for k in range(n):
        d.mos("n", f"l{k}", "bn", "0", 2)
        d.mos("p", f"h{k}", "bp", "vdd", 4)
        d.mos("n", f"o{k}", f"o{(k - 1) % n}", f"l{k}")
        d.mos("p", f"o{k}", f"o{(k - 1) % n}", f"h{k}", 2)


def amplifiers(d):
    """Two-stage amplifiers, some followers, some in a divider's loop, one behind another."""
    d.r("vdd", "bias", d.dice.uniform(5e3, 4e4))
    d.mos("n", "bias", "bias", "0", 2)
    d.vdc("in", round(d.top * d.dice.uniform(0.4, 0.7), 3))
    at = "in"
    for k in range(d.pick(2, 25)):
        t, m, x, y, f = (f"{c}{k}" for c in "tmxyf")
        d.mos("n", t, "bias", "0", 4)
        d.mos("n", m, f, t, 4)
        d.mos("n", x, at, t, 4)
        d.mos("p", m, m, "vdd", 4)
        d.mos("p", x, m, "vdd", 4)
        d.mos("p", y, x, "vdd", 8)
        d.mos("n", y, "bias", "0", 4)
        d.r(y, f, d.dice.uniform(1e3, 2e4))
        if d.dice.random() < 0.5:
            d.r(f, "0", d.dice.uniform(2e4, 2e5))
        at = d.dice.choice((y, "in"))


def references(d):
    """Self-biased references, each with a state in which nothing flows; some with a start-up."""
    for k in range(d.pick(1, 10)):
        n, p, s = f"n{k}", f"p{k}", f"s{k}"
        d.mos("n", n, n, "0", 1)
        d.mos("n", p, n, s, d.pick(4, 10))
        d.r(s, "0", d.dice.uniform(1e3, 3e4))
        d.mos("p", n, p, "vdd", 4)
        d.mos("p", p, p, "vdd", 4)
        d.mos("p", f"o{k}", p, "vdd", 4)
        d.r(f"o{k}", "0", d.dice.uniform(2e3, 2e4))
        if d.dice.random() < 0.5:
            d.r("vdd", n, d.dice.uniform(1e6, 1e8))


def mirrors(d):
    at = "vdd"
    for k in range(d.pick(3, 30)):
        d.r("vdd", f"a{k}", d.dice.uniform(3e3, 5e4))
        d.mos("n", f"a{k}", f"a{k}", f"b{k}", 2)
        d.mos("n", f"b{k}", f"b{k}", "0", 2)
        for j in range(d.pick(1, 5)):
            d.mos("n", f"c{k}_{j}", f"a{k}", f"e{k}_{j}", d.pick(1, 6))
            d.mos("n", f"e{k}_{j}", f"b{k}", "0", d.pick(1, 6))
            d.r("vdd", f"c{k}_{j}", d.dice.uniform(1e3, 2e4))


def shifters(d):
    """From a lower supply to the higher by a crossed pair."""
    d.vdc("low", round(d.top * d.dice.uniform(0.6, 0.95), 3))
    for k in range(d.pick(5, 80)):
        d.vdc(f"a{k}", d.dice.choice((0.0, round(d.top * 0.6, 3))))
        d.mos("n", f"b{k}", f"a{k}", "0")
        d.mos("p", f"b{k}", f"a{k}", "low", 2, "low")
        d.mos("n", f"x{k}", f"a{k}", "0", 6)
        d.mos("n", f"y{k}", f"b{k}", "0", 6)
        d.mos("p", f"x{k}", f"y{k}", "vdd")
        d.mos("p", f"y{k}", f"x{k}", "vdd")
        d.inv(f"y{k}", f"z{k}")


def comparators(d):
    """Clocked comparators before their edge or after it, each with a latch behind it that is given a side."""
    d.vdc("ck", d.rail())
    for k in range(d.pick(4, 60)):
        for side in "ab":
            d.vdc(f"i{side}{k}", round(d.top * d.dice.uniform(0.4, 0.8), 4))
        t, u, v, p, q = (f"{c}{k}" for c in "tuvpq")
        d.mos("n", t, "ck", "0", 4)
        d.mos("n", u, f"ia{k}", t, 4)
        d.mos("n", v, f"ib{k}", t, 4)
        d.mos("n", p, q, u, 2)
        d.mos("n", q, p, v, 2)
        for a, b in ((p, q), (q, p)):
            d.mos("p", a, b, "vdd", 2)
            d.mos("p", a, "ck", "vdd", 2)
        d.gate("nand", [p, f"lb{k}"], f"l{k}")
        d.gate("nand", [q, f"l{k}"], f"lb{k}")
        high = d.dice.random() < 0.5
        d.hold(f"l{k}", d.top if high else 0.0)
        d.hold(f"lb{k}", 0.0 if high else d.top)


def hung(cell):
    """Logic, then cells whose inputs are its gates, then logic behind the cells and it."""
    def kind(d):
        logic(d)
        gates = [n for n in d.nodes if re.fullmatch(r"g\d+", n)]
        d.vdc("ck", d.rail())
        d.inv("ck", "ckb")
        behind = []
        for k in range(d.pick(4, 60)):
            q, b = cell(d, k, d.dice.sample(gates, 2))
            behind += [q, b]
            high = d.dice.random() < 0.5
            if CELLS == "named":
                d.hold(q, d.top if high else 0.0)
                d.hold(b, 0.0 if high else d.top)
        for k in range(d.pick(20, 150)):
            d.gate(d.dice.choice(("nand", "nor")), d.dice.sample(behind + gates, 2), f"h{k}")
    kind.__name__ = "hung" + cell.__name__
    return kind


def latch(d, k, inputs):
    on, off = d.dice.choice((("ck", "ckb"), ("ckb", "ck")))
    d.mos("n", f"q{k}", on, inputs[0])
    d.mos("p", f"q{k}", off, inputs[0], 2)
    d.inv(f"q{k}", f"qb{k}")
    d.inv(f"qb{k}", f"f{k}", 1, d.pick(1, 3))
    d.mos("n", f"q{k}", off, f"f{k}")
    d.mos("p", f"q{k}", on, f"f{k}")
    return f"q{k}", f"qb{k}"


def bit(d, k, inputs):
    """Six transistors, its lines two gates of the logic, its word line the clock."""
    d.inv(f"qb{k}", f"q{k}", 3, 1)
    d.inv(f"q{k}", f"qb{k}", 3, 1)
    d.mos("n", inputs[0], "ck", f"q{k}")
    d.mos("n", inputs[1], "ck", f"qb{k}")
    return f"q{k}", f"qb{k}"


def comparator(d, k, inputs):
    t, u, v, p, q = (f"{c}{k}" for c in "tuvpq")
    d.mos("n", t, "ck", "0", 4)
    d.mos("n", u, inputs[0], t, 4)
    d.mos("n", v, inputs[1], t, 4)
    d.mos("n", p, q, u, 2)
    d.mos("n", q, p, v, 2)
    for a, b in ((p, q), (q, p)):
        d.mos("p", a, b, "vdd", 2)
        d.mos("p", a, "ck", "vdd", 2)
    d.gate("nand", [p, f"lb{k}"], f"l{k}")
    d.gate("nand", [q, f"l{k}"], f"lb{k}")
    return f"l{k}", f"lb{k}"


def trigger(d, k, inputs):
    """A Schmitt trigger whose input a divider holds inside its hysteresis, between a gate and the middle."""
    d.r(inputs[0], f"x{k}", d.dice.uniform(1e4, 1e5))
    d.r("vdd", f"x{k}", d.dice.uniform(2e4, 2e5))
    d.r(f"x{k}", "0", d.dice.uniform(2e4, 2e5))
    a, y = f"x{k}", f"y{k}"
    d.mos("n", y, a, f"{y}n", 2)
    d.mos("n", f"{y}n", a, "0", 2)
    d.mos("p", y, a, f"{y}p", 4)
    d.mos("p", f"{y}p", a, "vdd", 4)
    d.mos("n", "vdd", y, f"{y}n", d.pick(1, 4))
    d.mos("p", "0", y, f"{y}p", d.pick(1, 8))
    d.inv(y, f"z{k}")
    return y, f"z{k}"


KINDS = tuple(hung(cell) for cell in (latch, bit, comparator, trigger)) if CELLS else (logic, wires, mesh, shared, chain_mid, passes, latches, memory, schmitt, rings, starved, amplifiers, references, mirrors, shifters, comparators)
os.makedirs(into, exist_ok=True)
for kind in KINDS:
    for family in FAMILIES:
        deck = Deck(kind.__name__, family)
        kind(deck)
        deck.write()
