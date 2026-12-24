"""The circuits made to fill a cell: our own logic, latch and grid blocks with one thing changed (circuits.tsv, `built`)."""
import math
import random

import compare
import deck
from deck import Deck, fet


def logic(layers, width, end, title):
    return deck.of(compare.with_analysis(compare.logic(layers, width), ("tran", 10e-12, end)), title)


def spread(d, count=24):
    """Watches that many gate outputs, spread over the circuit."""
    outs = [n for n in d.nodes if n.startswith("g") and not n.endswith("_x")]
    d.watch = [outs[(2 * k + 1) * len(outs) // (2 * count)] for k in range(count)] if len(outs) > count else outs
    return d


def rename(d, old, new, items):
    """Moves the ends of `items` (indices) from node `old` to `new`."""
    d.node(new)
    for at in items:
        kind, nodes, values = d.items[at]
        d.items[at] = (kind, [new if n == old else n for n in nodes], values)


def bonded(d):
    """The supply behind a bond wire: 1 nH and 0.1 ohm, 10 pF on the die."""
    rename(d, "vdd", "vdd_die", [k for k, item in enumerate(d.items) if item[0] == "x"])
    d.l("vdd", "vdd_wire", 1e-9)
    d.r("vdd_wire", "vdd_die", 0.1)
    d.c("vdd_die", "0", 10e-12)
    return spread(d)


def logic_1k_coil():
    return bonded(logic(12, 25, 2e-9, "logic_1k behind one bond wire"))


def logic_10k_coil():
    return bonded(logic(24, 125, 0.36e-9, "logic_10k behind one bond wire"))


def driver_of(d, node):
    """The items that drive `node`: the devices whose drain it is."""
    return [k for k, (kind, nodes, _) in enumerate(d.items) if kind == "x" and nodes[0] == node]


def logic_1k_ammeter():
    d = logic(12, 25, 2e-9, "logic_1k with a zero volt source in one wire")
    rename(d, "g5_10", "g5_10_a", driver_of(d, "g5_10"))
    d.v("vsense", "g5_10_a", "g5_10", ("dc", 0.0))
    return spread(d)


def logic_1k_resistive():
    d = logic(12, 25, 2e-9, "logic_1k, a drain and a source node in every transistor")
    for name in ("nch", "pch"):
        d.bsim4(name, name, rdsmod=1.0, rsh=5.0)
    d.items = [(kind, nodes, (v[0], v[1] | {"nrd": 1.0, "nrs": 1.0}, v[2]) if kind == "x" else v) for kind, nodes, v in d.items]
    return spread(d)


def logic_1k_flipflop():
    d = logic(12, 25, 2e-9, "logic_1k and one divider by two")
    d.toggle("p0", "divided")
    d.c("divided", "0", 1e-15)
    return spread(d)


def logic_1k_switch():
    d = logic(12, 25, 2e-9, "logic_1k, its supply through a switch")
    rename(d, "vdd", "vdd_on", [k for k, item in enumerate(d.items) if item[0] == "x"])
    d.v("ven", "en", "0", ("pulse", 1.2, 0.0, 1e-9, 20e-12, 20e-12, 0.3e-9, 10e-9))
    d.switch("vdd", "vdd_on", "en", "0", 0.5, 1e9, 0.6, 0.1)
    d.c("vdd_on", "0", 1e-12)
    return spread(d)


def logic_1k_line():
    d = logic(12, 25, 2e-9, "logic_1k, one output through 50 ohm of line")
    d.line("g11_3", "far", 50.0, 100e-12)
    d.r("far", "0", 1e4)
    d.c("far", "0", 5e-15)
    return spread(d)


def logic_1k_psp():
    d = logic(12, 25, 2e-9, "logic_1k in PSP103")
    del d.lines["nch"], d.lines["pch"]
    d.model("nch", "psp103", type=1.0)
    d.model("pch", "psp103", type=-1.0)
    d.items = [(kind, nodes, (v[0], {"w": v[1]["w"], "l": v[1]["l"]}, v[2]) if kind == "x" else v) for kind, nodes, v in d.items]
    return spread(d)


def chain_1k_psp():
    d = Deck("500 inverters in PSP103")
    d.model("nch", "psp103", type=1.0)
    d.model("pch", "psp103", type=-1.0)
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    d.v("vin", "g0", "0", ("pulse", 0.0, 1.2, 0.1e-9, 50e-12, 50e-12, 0.45e-9, 1e-9))
    for k in range(500):
        d.x("pch", f"g{k + 1}", f"g{k}", "vdd", "vdd", w=0.8e-6, l=0.1e-6)
        d.x("nch", f"g{k + 1}", f"g{k}", "0", "0", w=0.4e-6, l=0.1e-6)
        d.c(f"g{k + 1}", "0", 2e-15)
    d.analysis = ("tran", 10e-12, 2e-9)
    return spread(d)


def logic_10k_mos1():
    d = logic(24, 125, 0.36e-9, "logic_10k in level 1")
    d.lines.clear()
    common = {"tox": 2e-9, "cgso": 3e-10, "cgdo": 3e-10, "cj": 1e-3, "cjsw": 1e-10, "lambda": 0.1, "gamma": 0.2, "phi": 0.8}
    d.model("nch", "mos1", type=1.0, vto=0.35, kp=4e-4, **common)
    d.model("pch", "mos1", type=-1.0, vto=-0.35, kp=1.6e-4, **common)
    return spread(d)


def logic_10k_asleep():
    d = logic(24, 125, 0.36e-9, "logic_10k, one input moves")
    moving = [k for k, item in enumerate(d.items) if item[0] == "v" and item[2][1][0] == "pulse"]
    for k in moving[1:]:
        kind, nodes, values = d.items[k]
        d.items[k] = (kind, nodes, (values[0], ("dc", values[1][1]), values[2]))
    return spread(d)


def logic_10k_awake():
    """125 chains of 40 inverters, every one switched by one clock of 200 ps: as deep as an edge travels."""
    d = Deck("10,000 transistors that all switch at every edge")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    d.v("vck", "ck", "0", ("pulse", 0.0, 1.2, 20e-12, 20e-12, 20e-12, 80e-12, 200e-12))
    for row in range(1250):
        last = "ck"
        for stage in range(4):
            out = f"g{row}_{stage}"
            fet(d, "pch", 0.8, out, last, "vdd", "vdd")
            fet(d, "nch", 0.4, out, last, "0", "0")
            last = out
    d.analysis = ("tran", 10e-12, 0.6e-9)
    return spread(d)


def logic_1k_pwl():
    d = logic(12, 25, 2e-9, "logic_1k on random bits")
    bits = random.Random(7)
    for k, (kind, nodes, values) in enumerate(d.items):
        if kind == "v" and values[1][0] == "pulse":
            corners, level = [(0.0, 0.0)], 0.0
            for bit in range(40):
                new = 1.2 * bits.randrange(2)
                at = 50e-12 * (bit + 1)
                corners += [(at - 10e-12, level), (at, new)]
                level = new
            d.items[k] = (kind, nodes, (values[0], ("pwl", corners), values[2]))
    return spread(d)


def five_transistor_amplifier(d, tag, plus, minus, out):
    """An nMOS pair with a mirror load and its tail."""
    fet(d, "nch", 4, f"{tag}m", plus, f"{tag}t", "0", length=0.3)
    fet(d, "nch", 4, out, minus, f"{tag}t", "0", length=0.3)
    fet(d, "pch", 4, f"{tag}m", f"{tag}m", "vdd", "vdd", length=0.3)
    fet(d, "pch", 4, out, f"{tag}m", "vdd", "vdd", length=0.3)
    fet(d, "nch", 4, f"{tag}t", "bias", "0", "0", length=0.5)


def filter_bank_1k(channels=100):
    d = Deck("100 followers, each on a sine of its own")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    d.v("vb", "bias", "0", ("dc", 0.5))
    for k in range(channels):
        d.v(f"vin{k}", f"in{k}", "0", ("sin", 0.7, 0.05, 20e6 * (1 + k / channels)), 1.0 if k == 0 else None)
        five_transistor_amplifier(d, f"a{k}", f"in{k}", f"f{k}", f"o{k}")
        for stage in range(2):  # a source follower after each amplifier
            fet(d, "nch", 8, "vdd", f"o{k}" if stage == 0 else f"b{k}", f"b{k}" if stage == 0 else f"f{k}", "0", length=0.1)
            fet(d, "nch", 2, f"b{k}" if stage == 0 else f"f{k}", "bias", "0", "0", length=0.3)
            break
        d.r(f"b{k}", f"f{k}", 1e4)
        d.c(f"f{k}", "0", 20e-15)
        d.c(f"o{k}", "0", 50e-15)
    d.analysis = ("tran", 100e-12, 100e-9)
    d.watch = [f"b{k}" for k in range(0, channels, 10)]
    return d


def latches_1k(count=250):
    d = Deck("1,000 transistors in latches that nothing sets")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    for k in range(count):
        for a, b in ((f"q{k}", f"n{k}"), (f"n{k}", f"q{k}")):
            fet(d, "pch", 0.8, a, b, "vdd", "vdd")
            fet(d, "nch", 0.4, a, b, "0", "0")
        d.r(f"q{k}", "vdd", 1e9 * (1 + k))  # a leak that tells one side from the other
    d.analysis = ("op",)
    d.watch = [f"q{k}" for k in range(0, count, 10)]
    return d


def ecl_chain_1k(stages=334):
    d = Deck("334 ECL stages, 1,002 bipolars")
    d.model("qn", "gummel_poon", type=1.0, **{"is": 1e-17, "bf": 100.0, "rb": 120.0, "rc": 40.0, "re": 8.0, "cje": 30e-15, "cjc": 20e-15, "cjs": 40e-15, "tf": 10e-12, "vaf": 40.0, "ikf": 5e-3})
    d.v("vee", "vee", "0", ("dc", -5.2))
    d.v("vbb", "vbb", "0", ("dc", -1.3))
    d.v("vin", "s", "0", ("pulse", -1.7, -0.9, 0.5e-9, 0.1e-9, 0.1e-9, 5e-9, 10e-9))
    last = "s"
    for k in range(stages):
        d.x("qn", f"a{k}", last, f"t{k}", "vee", area=1.0)
        d.x("qn", f"b{k}", "vbb", f"t{k}", "vee", area=1.0)
        d.r("0", f"a{k}", 220.0)
        d.r("0", f"b{k}", 245.0)
        d.r(f"t{k}", "vee", 780.0)
        d.x("qn", "0", f"b{k}", f"o{k}", "vee", area=1.0)
        d.r(f"o{k}", "vee", 2000.0)
        last = f"o{k}"
    d.analysis = ("tran", 100e-12, 10e-9)
    d.watch = [f"o{k}" for k in range(5, stages, 30)]
    return d


def schmitt_sweep():
    d = Deck("a bipolar Schmitt trigger, up and down")
    d.model("qn", "gummel_poon", type=1.0, **{"is": 1e-15, "bf": 80.0, "rb": 100.0, "rc": 10.0, "vaf": 50.0})
    d.v("vcc", "vcc", "0", ("dc", 5.0))
    d.v("vin", "s", "0", ("dc", 0.0))
    d.r("vcc", "c1", 2200.0)
    d.r("vcc", "c2", 1000.0)
    d.r("c1", "b2", 1000.0)
    d.r("b2", "0", 10000.0)
    d.r("e", "0", 330.0)
    d.r("s", "b1", 1000.0)
    d.x("qn", "c1", "b1", "e", "0", area=1.0)
    d.x("qn", "c2", "b2", "e", "0", area=1.0)
    d.analysis = ("dc", "vin", 0.0, 4.0, 0.01)
    d.watch = ["c1", "c2", "e"]
    return d


def grid(side, layers_ohms=0.05, pads=8, load=0.0, coil=0.0):
    """`side` by `side` nodes of a supply grid, a pad every `side / pads` nodes both ways."""
    d = Deck(f"a supply grid of {side} by {side}")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    draw = random.Random(3)
    pitch = max(side // pads, 1)
    for y in range(side):
        for x in range(side):
            if x:
                d.r(f"n{y}_{x - 1}", f"n{y}_{x}", layers_ohms)
            if y:
                d.r(f"n{y - 1}_{x}", f"n{y}_{x}", layers_ohms)
            if x % pitch == pitch // 2 and y % pitch == pitch // 2:
                if coil:
                    d.l("vdd", f"p{y}_{x}", coil)
                    d.r(f"p{y}_{x}", f"n{y}_{x}", 0.02)
                else:
                    d.r("vdd", f"n{y}_{x}", 0.02)
            if load:
                d.i(f"i{y}_{x}", f"n{y}_{x}", "0", ("dc", load * draw.random()))
    d.watch = [f"n{side // 2}_{side * k // 8}" for k in range(8)]
    return d


def grid_1m():
    return grid(1000, pads=20, load=2e-5)


def grid_ac_1k():
    d = grid(32, pads=4, coil=0.2e-9)
    d.bsim4("nch", "nch")
    draw = random.Random(5)
    for y in range(32):
        for x in range(32):
            d.c(f"n{y}_{x}", "0", 1e-12 * (1 + draw.random()))
            if (x + y) % 2:  # MOS decoupling
                fet(d, "nch", 10, "0", f"n{y}_{x}", "0", "0")
    d.v("vac", "probe", "0", ("dc", 0.0), 1.0)
    d.r("probe", "n16_16", 1.0)
    d.analysis = ("ac", "vac", 20, 1e6, 1e10)
    return d


def ring(stages, title):
    d = Deck(title)
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    for k in range(stages):
        fet(d, "pch", 0.8, f"g{k}", f"g{k - 1 if k else stages - 1}", "vdd", "vdd")
        fet(d, "nch", 0.4, f"g{k}", f"g{k - 1 if k else stages - 1}", "0", "0")
    d.starts = [("vdd", 1.2)] + [(f"g{k}", 1.2 * (k % 2)) for k in range(stages)]
    return d


def ring_pss_1k():
    d = ring(501, "a ring of 501 stages")
    d.analysis = ("tran", 100e-12, 12e-9)
    return spread(d, 8)


def full_adder(d, tag, a, b, carry, total, out):
    """The mirror adder, 28 transistors."""
    p, n = lambda w, *e: fet(d, "pch", w, *e, "vdd"), lambda w, *e: fet(d, "nch", w, *e, "0")
    co, so = f"{tag}co", f"{tag}so"
    p(1.6, f"{tag}p1", a, "vdd"); p(1.6, f"{tag}p1", b, "vdd"); p(1.6, co, carry, f"{tag}p1")
    p(1.6, f"{tag}p2", a, "vdd"); p(1.6, co, b, f"{tag}p2")
    n(0.8, f"{tag}n1", a, "0"); n(0.8, f"{tag}n1", b, "0"); n(0.8, co, carry, f"{tag}n1")
    n(0.8, f"{tag}n2", a, "0"); n(0.8, co, b, f"{tag}n2")
    for g in (a, b, carry):
        p(1.6, f"{tag}p3", g, "vdd"); n(0.8, f"{tag}n3", g, "0")
    p(1.6, so, co, f"{tag}p3"); n(0.8, so, co, f"{tag}n3")
    p(2.4, f"{tag}p4", a, "vdd"); p(2.4, f"{tag}p5", b, f"{tag}p4"); p(2.4, so, carry, f"{tag}p5")
    n(1.2, f"{tag}n4", a, "0"); n(1.2, f"{tag}n5", b, f"{tag}n4"); n(1.2, so, carry, f"{tag}n5")
    p(0.8, out, co, "vdd"); n(0.4, out, co, "0")
    p(0.8, total, so, "vdd"); n(0.4, total, so, "0")


def adder(bits=8, title="an 8 bit ripple adder", length=None):
    d = Deck(title)
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    d.v("va", "a", "0", ("pulse", 0.0, 1.2, 0.1e-9, 30e-12, 30e-12, 0.9e-9, 2e-9))
    carry = "0"
    for k in range(bits):
        full_adder(d, f"f{k}_", "a" if k == 0 else "0", "vdd", carry, f"s{k}", f"k{k}")
        carry = f"k{k}"
    d.analysis = ("tran", 10e-12, 1.5e-9)
    d.watch = [f"s{k}" for k in range(bits)] + [carry]
    return d


def adder_monte_carlo():
    return adder()


def bus_32(lines=32, segments=6):
    d = Deck("32 coupled wires with their drivers, every wire's capacitance to every other")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    bits = random.Random(11)
    for k in range(lines):
        corners, level = [(0.0, 0.0)], 0.0
        for bit in range(20):
            new, at = 1.2 * bits.randrange(2), 100e-12 * (bit + 1)
            corners += [(at - 20e-12, level), (at, new)]
            level = new
        d.v(f"vb{k}", f"b{k}", "0", ("pwl", corners))
        fet(d, "pch", 8, f"w{k}_0", f"b{k}", "vdd", "vdd")
        fet(d, "nch", 4, f"w{k}_0", f"b{k}", "0", "0")
        for s in range(segments):
            d.r(f"w{k}_{s}", f"w{k}_{s + 1}", 20.0)
            d.c(f"w{k}_{s + 1}", "0", 2e-15)
            for other in range(k):
                d.c(f"w{k}_{s + 1}", f"w{other}_{s + 1}", 6e-15 / (k - other) ** 1.3)
        fet(d, "pch", 0.8, f"r{k}", f"w{k}_{segments}", "vdd", "vdd")
        fet(d, "nch", 0.4, f"r{k}", f"w{k}_{segments}", "0", "0")
    d.analysis = ("tran", 10e-12, 2e-9)
    d.watch = [f"r{k}" for k in range(0, lines, 4)] + [f"w{k}_{segments}" for k in range(1, lines, 4)]
    return d


def load_switch():
    d = Deck("a power MOS on an inductive load, clamped")
    d.model("mn", "vdmos", type=1.0, vto=3.0, kp=20.0, rd=0.02, rs=0.01, rg=5.0, cgdmin=50e-12, cgdmax=800e-12, cgs=1.2e-9, cjo=600e-12, rb=0.01, tt=50e-9, mtriode=0.7, **{"lambda": 0.002, "is": 1e-11})
    d.model("dz", "diode", **{"is": 1e-9, "n": 1.05, "rs": 0.05, "cjo": 200e-12, "tt": 20e-9, "bv": 60.0, "ibv": 1e-3})
    d.v("vin", "vin", "0", ("dc", 24.0))
    d.v("vg", "g", "0", ("pulse", 0.0, 10.0, 1e-6, 50e-9, 50e-9, 20e-6, 50e-6))
    d.r("vin", "a", 4.0)
    d.l("a", "d", 100e-6)
    d.x("dz", "d", "vin", area=1.0)
    d.x("mn", "d", "g", "0")
    d.r("d", "0", 1e9)
    d.analysis = ("tran", 100e-9, 200e-6)
    d.watch = ["d", "a"]
    return d


def opamp_macromodel():
    d = Deck("a two-pole macromodel in an inverting amplifier, its output clamped")
    d.model("dc", "diode", **{"is": 1e-14, "n": 0.05})
    d.v("vin", "in", "0", ("pulse", 0.0, 0.5, 1e-6, 10e-9, 10e-9, 20e-6, 50e-6), 1.0)
    d.r("in", "x", 1e3)
    d.r("x", "out", 1e4)
    d.g("0", "p1", "0", "x", 1e-3)
    d.r("p1", "0", 1e8)
    d.c("p1", "0", 30e-12)
    d.e("p2d", "0", "p1", "0", 1.0)
    d.r("p2d", "p2", 1e3)
    d.c("p2", "0", 10e-12)
    d.e("drive", "0", "p2", "0", 1.0)
    d.r("drive", "out", 50.0)
    d.r("out", "0", 2e3)
    d.v("vtop", "top", "0", ("dc", 12.0))
    d.v("vbot", "bot", "0", ("dc", -12.0))
    d.x("dc", "p1", "top", area=1.0)
    d.x("dc", "bot", "p1", area=1.0)
    d.analysis = ("tran", 100e-9, 60e-6)
    d.watch = ["out", "p1"]
    return d


def colpitts():
    d = Deck("a bipolar Colpitts oscillator at 100 MHz")
    d.model("qn", "gummel_poon", type=1.0, **{"is": 1e-16, "bf": 100.0, "rb": 50.0, "rc": 5.0, "re": 1.0, "cje": 1e-12, "cjc": 0.5e-12, "tf": 20e-12, "vaf": 60.0})
    d.v("vcc", "vcc", "0", ("dc", 5.0))
    d.i("ikick", "c", "0", ("pulse", 0.0, 1e-3, 1e-9, 0.5e-9, 0.5e-9, 2e-9, 1.0))
    d.l("vcc", "c", 100e-9)
    d.r("vcc", "c", 2e3)
    d.c("c", "e", 50e-12)
    d.c("e", "0", 50e-12)
    d.r("vcc", "b", 2e4)
    d.r("b", "0", 1e4)
    d.c("b", "0", 10e-9)
    d.r("e", "0", 500.0)
    d.x("qn", "c", "b", "e", "0", area=1.0)
    d.analysis = ("tran", 0.5e-9, 1e-6)
    d.watch = ["c", "e"]
    return d


def behavioural_limiter():
    d = Deck("a transconductance that saturates, by an expression")
    d.v("vin", "in", "0", ("sin", 0.0, 1.0, 1e6), 1.0)
    d.b("0", "out", "1e-3*tanh(3*v(in))")
    d.r("out", "0", 1e3)
    d.c("out", "0", 10e-12)
    d.analysis, d.watch = ("tran", 10e-9, 5e-6), ["out"]
    return d
