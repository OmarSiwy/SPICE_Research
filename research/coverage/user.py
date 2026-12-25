"""The circuits a user would bring that are ours to publish (circuits.tsv, `user`); the fetched ones are in fetched.py.
Textbook topologies, sized here by hand: each is judged working by ngspice's own answer (`run.py working`)."""
import math
import random

from blocks import full_adder, ring, spread
from deck import Deck, fet

MOS = {"tox": 7.6e-9, "cgso": 3e-10, "cgdo": 3e-10, "cj": 9e-4, "cjsw": 3e-10, "gamma": 0.5, "phi": 0.8, "lambda": 0.06, "tnom": 27.0}


def level1(d):
    d.model("mn", "mos1", type=1.0, vto=0.6, kp=170e-6, **MOS)
    d.model("mp", "mos1", type=-1.0, vto=-0.7, kp=58e-6, **MOS)


def mos(d, model, width, drain, gate, source, bulk, length=1.0, m=1):
    w, l = width * 1e-6, length * 1e-6
    d.x(model, drain, gate, source, bulk, m=m, w=w, l=l, ad=w * 1e-6, **{"as": w * 1e-6}, pd=2 * w + 2e-6, ps=2 * w + 2e-6)


def ldo_load_step():
    d = Deck("an LDO, 3.3 to 1.8 V, its load stepped from 1 to 50 mA")
    level1(d)
    d.v("vin", "vin", "0", ("dc", 3.3))
    d.v("vref", "ref", "0", ("dc", 0.9), 1.0)
    d.r("vin", "bias", 120e3)
    mos(d, "mn", 10, "bias", "bias", "0", "0")
    mos(d, "mn", 40, "tail", "bias", "0", "0")
    mos(d, "mn", 40, "m", "fb", "tail", "0")
    mos(d, "mn", 40, "gate", "ref", "tail", "0")
    mos(d, "mp", 40, "m", "m", "vin", "vin")
    mos(d, "mp", 40, "gate", "m", "vin", "vin")
    mos(d, "mp", 200, "out", "gate", "vin", "vin", length=0.35, m=100)
    d.r("out", "fb", 1e5)
    d.r("fb", "0", 1e5)
    d.c("out", "fb", 2e-12)
    d.r("out", "cap", 0.05)
    d.c("cap", "0", 1e-6)
    d.i("iload", "out", "0", ("pulse", 1e-3, 50e-3, 20e-6, 100e-9, 100e-9, 80e-6, 200e-6))
    d.analysis, d.watch = ("tran", 100e-9, 200e-6), ["out", "gate"]
    return d


def bandgap():
    d = Deck("a Brokaw bandgap, its supply swept and ramped")
    level1(d)
    d.model("qn", "gummel_poon", type=1.0, **{"is": 5e-17, "bf": 80.0, "rb": 200.0, "rc": 50.0, "re": 5.0, "vaf": 60.0, "cje": 40e-15, "cjc": 30e-15, "tf": 50e-12, "xti": 3.0, "eg": 1.12})
    d.v("vdd", "vdd", "0", ("pwl", [(0.0, 0.0), (10e-6, 3.3), (30e-6, 3.3), (31e-6, 2.7), (50e-6, 2.7)]))
    mos(d, "mp", 20, "c1", "c1", "vdd", "vdd", length=2)
    mos(d, "mp", 20, "c2", "c1", "vdd", "vdd", length=2)
    d.x("qn", "c1", "vbg", "e1", "0", area=8.0)
    d.x("qn", "c2", "vbg", "e2", "0", area=1.0)
    d.r("e1", "e2", 5.4e3)
    d.r("e2", "0", 27.5e3)
    mos(d, "mn", 50, "vdd", "c2", "vbg", "0")
    d.r("vbg", "0", 500e3)
    d.r("vdd", "vbg", 1.5e6)  # what starts it: without it the circuit stays at its other operating point
    d.c("c2", "0", 5e-12)
    d.c("vbg", "0", 10e-12)
    d.analysis, d.watch = ("tran", 50e-9, 50e-6), ["vbg", "c2"]
    return d


def two_stage(d, plus, minus, out):
    fet(d, "nch", 8, "am", minus, "at", "0", length=0.3)
    fet(d, "nch", 8, "ao", plus, "at", "0", length=0.3)
    fet(d, "pch", 8, "am", "am", "vdd", "vdd", length=0.3)
    fet(d, "pch", 8, "ao", "am", "vdd", "vdd", length=0.3)
    fet(d, "nch", 8, "at", "bias", "0", "0", length=0.5)
    fet(d, "pch", 40, out, "ao", "vdd", "vdd", length=0.2)
    fet(d, "nch", 20, out, "bias", "0", "0", length=0.5)
    fet(d, "nch", 4, "bias", "bias", "0", "0", length=0.5)
    d.r("vdd", "bias", 35e3)
    d.r("ao", "z", 1.5e3)
    d.c("z", out, 0.5e-12)


def opamp_two_stage():
    d = Deck("a two-stage Miller opamp as a follower")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    d.v("vin", "in", "0", ("sin", 0.7, 0.1, 2e6), 1.0)
    two_stage(d, "in", "out", "out")
    d.c("out", "0", 1e-12)
    d.analysis, d.watch = ("tran", 1e-9, 2e-6), ["out", "ao"]
    return d


def lc_vco():
    d = Deck("a 5 GHz cross-coupled oscillator with junction varactors")
    d.bsim4("nch", "nch")
    d.model("dv", "diode", **{"is": 1e-16, "rs": 2.0, "cjo": 400e-15, "vj": 0.7, "m": 0.4})
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    d.v("vt", "tune", "0", ("dc", 0.2))
    d.v("vb", "bias", "0", ("dc", 0.6))
    for a, b in (("p", "n"), ("n", "p")):
        d.l("vdd", f"l{a}", 1e-9)
        d.r(f"l{a}", a, 1.5)
        d.c(a, "0", 500e-15)
        fet(d, "nch", 24, a, b, "tail", "0")
        d.x("dv", "tune", a, area=1.0)
    fet(d, "nch", 60, "tail", "bias", "0", "0", length=0.2)
    d.starts = [("vdd", 1.2), ("tune", 0.2), ("bias", 0.6), ("lp", 1.2), ("ln", 1.2), ("p", 1.25), ("n", 1.15)]
    d.analysis, d.watch = ("tran", 10e-12, 20e-9), ["p", "n"]
    return d


def nand(d, out, *inputs, width=0.8):
    last = "0"
    for k, gate in enumerate(inputs):
        fet(d, "pch", width, out, gate, "vdd", "vdd")
        node = out if k == len(inputs) - 1 else f"{out}_{k}"
        fet(d, "nch", width, node, gate, last, "0")
        last = node


def inverter(d, out, gate, wide=1.0):
    fet(d, "pch", 0.8 * wide, out, gate, "vdd", "vdd")
    fet(d, "nch", 0.4 * wide, out, gate, "0", "0")


def divider(d, tag, clock, out):
    """A divide by two: a true single phase clocked flip-flop, 9 transistors and an inverter."""
    a, b, q = f"{tag}a", f"{tag}b", f"{tag}q"
    fet(d, "pch", 1.6, f"{tag}1", q, "vdd", "vdd"); fet(d, "pch", 1.6, a, clock, f"{tag}1", "vdd"); fet(d, "nch", 0.4, a, q, "0", "0")
    fet(d, "pch", 0.8, b, clock, "vdd", "vdd"); fet(d, "nch", 0.8, b, a, f"{tag}2", "0"); fet(d, "nch", 0.8, f"{tag}2", clock, "0", "0")
    fet(d, "pch", 0.8, q, b, "vdd", "vdd"); fet(d, "nch", 0.8, q, clock, f"{tag}3", "0"); fet(d, "nch", 0.8, f"{tag}3", b, "0", "0")
    inverter(d, out, q)


def pll(stages=5, dividers=3, end=2e-6, extra=0):
    d = Deck("a charge-pump PLL in transistors, from rest to lock")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    d.v("vref", "ref", "0", ("pulse", 0.0, 1.2, 1e-9, 50e-12, 50e-12, 12.45e-9, 25e-9))
    # Current-starved ring, its rows mirrored from the control voltage.
    fet(d, "nch", 1.2, "vm", "ctl", "0", "0", length=0.2)
    fet(d, "pch", 2.4, "vm", "vm", "vdd", "vdd", length=0.2)
    for k in range(stages):
        fet(d, "pch", 2.4, f"u{k}", "vm", "vdd", "vdd", length=0.2)
        fet(d, "pch", 0.8, f"o{k}", f"o{k - 1 if k else stages - 1}", f"u{k}", "vdd")
        fet(d, "nch", 0.4, f"o{k}", f"o{k - 1 if k else stages - 1}", f"v{k}", "0")
        fet(d, "nch", 1.2, f"v{k}", "ctl", "0", "0", length=0.2)
        d.c(f"o{k}", "0", 1e-15)
    inverter(d, "ck0", "o0", 1.0)
    inverter(d, "ck1", "ck0", 2.0)
    clock = "ck1"
    for k in range(dividers):
        divider(d, f"d{k}", clock, f"q{k}")
        clock = f"q{k}"
    # The nine-gate phase and frequency detector.
    for side, edge in (("a", "ref"), ("b", clock)):
        nand(d, f"{side}1", edge, f"{side}up")
        nand(d, f"{side}2", f"{side}1", f"{side}3")
        nand(d, f"{side}3", f"{side}2", "rst")
        nand(d, f"{side}up", f"{side}1", f"{side}2", "rst")
    nand(d, "rst", "a1", "a2", "b1", "b2")
    inverter(d, "up", "aup")
    inverter(d, "upb", "up")
    inverter(d, "dn", "bup")
    d.v("vbp", "bp", "0", ("dc", 0.6))
    d.v("vbn", "bn", "0", ("dc", 0.55))
    fet(d, "pch", 1.0, "ps", "bp", "vdd", "vdd", length=0.5); fet(d, "pch", 1.0, "ctl", "upb", "ps", "vdd")
    fet(d, "nch", 0.5, "ns", "bn", "0", "0", length=0.5); fet(d, "nch", 0.5, "ctl", "dn", "ns", "0")
    d.r("ctl", "lf", 8e3)
    d.c("lf", "0", 4e-12)
    d.c("ctl", "0", 0.3e-12)
    for k in range(extra):  # the logic that such a clock drives
        inverter(d, f"x{k}", clock if k % 8 == 0 else f"x{k - 1}")
    d.starts = [("vdd", 1.2), ("bp", 0.6), ("bn", 0.55), ("vm", 0.8), ("ctl", 0.45), ("lf", 0.45)] + [(f"o{k}", 1.2 * (k % 2)) for k in range(stages)]
    # Every latch on one side: from zero volts on both they fall where rounding sends them, and two simulators then run two circuits.
    high = ["ck0", "d0a", "a1", "a3", "aup", "b2", "bup", "rst", "upb"] + [f"{name}{k}{end_}" for k in range(dividers) for name, end_ in (("q", ""), ("d", "b"))]
    d.starts += [(n, 1.2) for n in high] + [(f"x{k}", 1.2 * (k % 8 % 2)) for k in range(extra)]
    d.analysis, d.watch = ("tran", 100e-12, end), ["ctl", clock, "o0"]
    return d


def pll_with_loop():
    return pll()


def pll_1k():
    return pll(dividers=3, end=0.3e-6, extra=480)


def buck_converter():
    d = Deck("a buck converter, 12 to 5 V at 100 kHz, open loop, from rest")
    d.model("mp", "vdmos", type=-1.0, vto=-3.0, kp=15.0, rd=0.03, rs=0.01, rg=3.0, cgdmin=80e-12, cgdmax=900e-12, cgs=1.5e-9, cjo=700e-12, rb=0.01, tt=60e-9, mtriode=0.7, **{"lambda": 0.002, "is": 1e-11})
    d.model("ds", "diode", **{"is": 1e-6, "n": 1.05, "rs": 0.03, "cjo": 300e-12, "eg": 0.69, "xti": 2.0})
    d.v("vin", "vin", "0", ("dc", 12.0))
    d.v("vg", "drv", "0", ("pulse", 12.0, 2.0, 1e-6, 50e-9, 50e-9, 4.2e-6, 10e-6))
    d.r("drv", "g", 5.0)
    d.x("mp", "sw", "g", "vin")
    d.x("ds", "0", "sw", area=1.0)
    d.l("sw", "a", 22e-6)
    d.r("a", "out", 0.03)
    d.r("out", "cap", 0.02)
    d.c("cap", "0", 100e-6)
    d.r("out", "0", 5.0)
    d.analysis, d.watch = ("tran", 1e-6, 2e-3), ["out", "sw"]
    return d


def gilbert_mixer():
    d = Deck("a Gilbert mixer, 910 MHz to 10 MHz")
    d.model("qn", "gummel_poon", type=1.0, **{"is": 2e-17, "bf": 120.0, "rb": 60.0, "rc": 15.0, "re": 2.0, "cje": 40e-15, "cjc": 25e-15, "cjs": 40e-15, "tf": 6e-12, "vaf": 50.0, "ikf": 20e-3})
    d.v("vcc", "vcc", "0", ("dc", 3.3))
    d.v("vbr", "br", "0", ("dc", 1.2))
    d.v("vbl", "bl", "0", ("dc", 2.2))
    d.v("vrf", "rfp", "br", ("sin", 0.0, 10e-3, 910e6), 1.0)
    d.v("vlo", "lop", "bl", ("sin", 0.0, 0.2, 900e6))
    for k, (base, tail) in enumerate((("rfp", "t0"), ("br", "t1"))):
        d.x("qn", tail, base, f"e{k}", "0", area=2.0)
        d.l(f"e{k}", "ee", 0.5e-9)
    d.x("qn", "ifp", "lop", "t0", "0", area=1.0); d.x("qn", "ifn", "bl", "t0", "0", area=1.0)
    d.x("qn", "ifn", "lop", "t1", "0", area=1.0); d.x("qn", "ifp", "bl", "t1", "0", area=1.0)
    d.r("ee", "0", 150.0)
    for out in ("ifp", "ifn"):
        d.r("vcc", out, 400.0)
        d.c("vcc", out, 10e-12)
    d.analysis, d.watch = ("tran", 0.05e-9, 200e-9), ["ifp", "ifn"]
    return d


def sense_amp_column(rows=256, columns=8):
    d = Deck("8 columns of 256 cells, one word line, sense amplifiers")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    d.v("vpre", "pre", "0", ("pulse", 0.0, 1.2, 0.2e-9, 30e-12, 30e-12, 5e-9, 10e-9))
    d.v("vsae", "sae", "0", ("pulse", 0.0, 1.2, 0.9e-9, 30e-12, 30e-12, 5e-9, 10e-9))
    for y in range(rows):
        d.v(f"vwl{y}", f"wl{y}", "0", ("pulse", 0.0, 1.2, 0.3e-9, 30e-12, 30e-12, 5e-9, 10e-9) if y == rows // 2 else ("dc", 0.0))
    data = random.Random(2)
    for x in range(columns):
        for side in ("bl", "br"):
            fet(d, "pch", 4, f"{side}{x}_0", "pre", "vdd", "vdd")
            for y in range(rows):
                if y % 32 == 31:
                    d.r(f"{side}{x}_{y // 32}", f"{side}{x}_{y // 32 + 1}", 30.0)
        for y in range(rows):
            q, n, near = f"q{x}_{y}", f"n{x}_{y}", (y // 32)
            fet(d, "pch", 0.2, q, n, "vdd", "vdd"); fet(d, "nch", 0.4, q, n, "0", "0")
            fet(d, "pch", 0.2, n, q, "vdd", "vdd"); fet(d, "nch", 0.4, n, q, "0", "0")
            fet(d, "nch", 0.3, f"bl{x}_{near}", f"wl{y}", q, "0"); fet(d, "nch", 0.3, f"br{x}_{near}", f"wl{y}", n, "0")
            one = data.randrange(2)
            d.nodesets += [(q, 1.2 * one), (n, 1.2 * (1 - one))]
        for a, b, bit in ((f"s{x}", f"t{x}", "bl"), (f"t{x}", f"s{x}", "br")):
            fet(d, "pch", 1.0, a, b, "vdd", "vdd"); fet(d, "nch", 1.0, a, b, f"st{x}", "0")
            fet(d, "pch", 1.0, a, "sae", f"{bit}{x}_0", "vdd")
        fet(d, "nch", 2.0, f"st{x}", "sae", "0", "0")
    d.analysis = ("tran", 10e-12, 2e-9)
    d.watch = [f"{n}{x}" for x in range(columns) for n in "st"] + ["bl0_0", "br0_0", f"q0_{rows // 2}"]
    return d


def clock_tree(levels=8, shift=0.0):
    d = Deck("a clock tree of 255 buffers with its wires")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2 + shift))
    d.v("vck", "t1", "0", ("pulse", 0.0, 1.2 + shift, 0.1e-9, 30e-12, 30e-12, 0.97e-9, 2e-9))
    for k in range(1, 2 ** levels):
        wide = 2 ** max(0, 3 - k.bit_length() // 2)
        inverter(d, f"m{k}", f"t{k}", wide)
        inverter(d, f"b{k}", f"m{k}", 3 * wide)
        for side in (0, 1):
            last, child = f"b{k}", 2 * k + side
            for s in range(4):
                node = f"t{child}" if s == 3 else f"w{child}_{s}"
                d.r(last, node, 15.0)
                d.c(node, "0", 4e-15)
                last = node
    d.analysis = ("tran", 10e-12, 5e-9)
    d.watch = [f"t{2 ** levels + 16 * k}" for k in range(16)]
    return d


def line_driver():
    d = Deck("a line driver, its clamps, 50 ohm of line and the receiver")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.model("dc", "diode", **{"is": 1e-15, "rs": 2.0, "cjo": 200e-15, "tt": 1e-10})
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    draw, corners, level = random.Random(9), [(0.0, 0.0)], 0.0
    for bit in range(40):
        new, at = 1.2 * draw.randrange(2), 0.5e-9 * (bit + 1)
        corners += [(at - 40e-12, level), (at, new)]
        level = new
    d.v("vin", "in", "0", ("pwl", corners))
    inverter(d, "a", "in", 10)
    inverter(d, "pad", "a", 60)
    d.line("pad", "far", 50.0, 700e-12)
    d.r("far", "vtt", 50.0)
    d.v("vtt", "vtt", "0", ("dc", 0.6))
    for node in ("pad", "far"):
        d.x("dc", node, "vdd", area=4.0)
        d.x("dc", "0", node, area=4.0)
    inverter(d, "rx", "far", 4)
    d.c("rx", "0", 20e-15)
    d.analysis, d.watch = ("tran", 10e-12, 20e-9), ["pad", "far", "rx"]
    return d


def crystal_oscillator():
    d = Deck("a 32 MHz Pierce oscillator, Q of 50,000")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    inverter(d, "x2", "x1", 10)
    d.r("x1", "x2", 1e6)
    d.c("x1", "0", 10e-12)
    d.c("x2", "0", 10e-12)
    d.c("x1", "x2", 1e-12)
    d.c("x1", "a", 2.5e-15)
    d.l("a", "b", 9.9e-3)
    d.r("b", "x2", 40.0)
    # A crystal takes milliseconds to build up; this one rings already, 0.25 mA in its motional arm.
    d.starts = [("vdd", 1.2), ("x1", 0.5666), ("x2", 0.5666), ("a", 500.0), ("b", 0.5666)]
    d.analysis, d.watch = ("tran", 2e-9, 60e-6), ["x1", "x2"]
    return d


def linear_supply():
    d = Deck("a mains transformer, a bridge and a series regulator, 50 Hz")
    d.model("dr", "diode", **{"is": 7e-9, "n": 1.8, "rs": 0.04, "cjo": 25e-12, "tt": 5e-6})
    d.model("dz", "diode", **{"is": 1e-12, "n": 1.0, "rs": 3.0, "cjo": 100e-12, "bv": 10.0, "ibv": 5e-3})
    d.model("qn", "gummel_poon", type=1.0, **{"is": 1e-12, "bf": 60.0, "rb": 2.0, "rc": 0.1, "re": 0.05, "cje": 500e-12, "cjc": 200e-12, "tf": 20e-9, "vaf": 100.0, "ikf": 2.0})
    d.v("vac", "line", "0", ("sin", 0.0, 325.0, 50.0))
    d.r("line", "p", 20.0)
    d.l("p", "0", 10.0, name="1")
    d.l("sa", "sb", 0.0334, name="2")
    d.k("1", "2", 0.9995)
    d.r("sb", "0", 1e7)
    for a, b in (("sa", "raw"), ("sb", "raw"), ("neg", "sa"), ("neg", "sb")):
        d.x("dr", a, b, area=1.0)
    d.r("neg", "0", 1e-3)
    d.c("raw", "neg", 2200e-6)
    d.r("raw", "ref", 470.0)
    d.x("dz", "neg", "ref", area=1.0)
    d.x("qn", "raw", "ref", "out", "0", area=1.0)
    d.c("out", "neg", 10e-6)
    d.r("out", "neg", 50.0)
    d.analysis, d.watch = ("tran", 100e-6, 100e-3), ["out", "raw", "sa"]
    return d


def charge_pump(stages=10):
    d = Deck("a Dickson charge pump of ten stages")
    d.model("ds", "diode", **{"is": 1e-9, "n": 1.05, "rs": 20.0, "cjo": 50e-15, "eg": 0.69, "xti": 2.0})
    d.v("vin", "vin", "0", ("dc", 1.2))
    d.v("va", "pa", "0", ("pulse", 0.0, 1.2, 10e-9, 1e-9, 1e-9, 48e-9, 100e-9))
    d.v("vb", "pb", "0", ("pulse", 1.2, 0.0, 10e-9, 1e-9, 1e-9, 48e-9, 100e-9))
    last = "vin"
    for k in range(stages):
        d.x("ds", last, f"s{k}", area=1.0)
        d.c(f"s{k}", "pa" if k % 2 else "pb", 5e-12)
        last = f"s{k}"
    d.x("ds", last, "out", area=1.0)
    d.c("out", "0", 20e-12)
    d.r("out", "0", 5e6)
    d.analysis, d.watch = ("tran", 2e-9, 40e-6), ["out", "s4"]
    return d


def soi_ring():
    d = ring(501, "a ring of 501 stages in SOI, bodies afloat")
    d.lines.clear()
    common = {"tox": 5e-9, "tsi": 1e-7, "tbox": 1e-7}
    d.model("nch", "b3soidd", type=1.0, vth0=0.4, u0=400.0, **common)
    d.model("pch", "b3soidd", type=-1.0, vth0=-0.4, u0=130.0, **common)
    d.items = [(kind, nodes, (v[0], {"w": 5 * v[1]["w"], "l": 0.25e-6}, v[2]) if kind == "x" else v) for kind, nodes, v in d.items]
    d.items = [(kind, nodes[:3] + ["0"] if kind == "x" else nodes, v) for kind, nodes, v in d.items]
    for k in range(501):
        d.c(f"g{k}", "0", 2e-15)
    d.analysis = ("tran", 100e-12, 5e-9)
    return spread(d, 8)


def strongarm_offset(seed=0):
    d = Deck("a StrongARM latch, one draw of mismatch")
    draw = random.Random(seed)
    for name in ("m1", "m2", "m3", "m4"):  # the pair and the lower latch, each its own card
        d.bsim4(name, "nch", delvto=draw.gauss(0, 5e-3))
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    d.v("vck", "ck", "0", ("pulse", 0.0, 1.2, 0.2e-9, 30e-12, 30e-12, 1.5e-9, 3e-9))
    d.v("vp", "inp", "0", ("dc", 0.705))
    d.v("vn", "inn", "0", ("dc", 0.7))
    fet(d, "nch", 4, "tail", "ck", "0", "0")
    fet(d, "m1", 4, "xa", "inp", "tail", "0"); fet(d, "m2", 4, "xb", "inn", "tail", "0")
    fet(d, "m3", 2, "oa", "ob", "xa", "0"); fet(d, "m4", 2, "ob", "oa", "xb", "0")
    fet(d, "pch", 2, "oa", "ob", "vdd", "vdd"); fet(d, "pch", 2, "ob", "oa", "vdd", "vdd")
    for node in ("oa", "ob", "xa", "xb"):
        fet(d, "pch", 1, node, "ck", "vdd", "vdd")
    d.c("oa", "0", 5e-15)
    d.c("ob", "0", 5e-15)
    d.analysis, d.watch = ("tran", 5e-12, 1.6e-9), ["oa", "ob"]
    return d


def cell_corners(slope=50e-12, load=5e-15, supply=1.2, shift=0.0):
    d = Deck("a full adder under one slope, load and corner of a library's characterisation")
    d.bsim4("nch", "nch", delvto=shift)
    d.bsim4("pch", "pch", delvto=-shift)
    d.v("vdd", "vdd", "0", ("dc", supply))
    d.v("va", "a", "0", ("pwl", [(0.0, 0.0), (0.2e-9, 0.0), (0.2e-9 + slope, supply), (1.2e-9, supply), (1.2e-9 + slope, 0.0)]))
    full_adder(d, "f", "a", "vdd", "0", "s", "co")
    d.c("s", "0", load)
    d.c("co", "0", load)
    d.analysis, d.watch = ("tran", 10e-12, 2.4e-9), ["s", "co"]
    return d


def lna_sige():
    d = Deck("a 5 GHz amplifier in a SiGe bipolar with its bond wires")
    d.model("qh", "vbic13_4t", **{"is": 5e-18, "nf": 1.0, "ibei": 2e-20, "iben": 1e-17, "ibci": 1e-20, "ibcn": 1e-17, "rcx": 8.0, "rci": 10.0, "rbx": 12.0, "rbi": 30.0, "re": 2.0, "rs": 20.0, "cje": 30e-15, "cjc": 8e-15, "cjcp": 15e-15, "tf": 1.2e-12, "tr": 1e-11, "vef": 80.0, "ver": 5.0, "ikf": 20e-3, "kfn": 1e-9})
    d.v("vcc", "vcc", "0", ("dc", 2.5))
    d.v("vin", "s", "0", ("sin", 0.0, 1e-3, 5e9), 1.0)
    d.r("s", "a", 50.0)
    d.c("a", "b0", 2e-12)
    d.l("b0", "b", 1.5e-9)
    d.v("vb", "bias", "0", ("dc", 0.92))
    d.r("bias", "b", 3e3)
    d.x("qh", "x", "b", "e", "0")
    d.l("e", "0", 0.2e-9)
    d.v("vcas", "cas", "0", ("dc", 1.7))
    d.x("qh", "c", "cas", "x", "0")
    d.l("vcc", "c", 1.2e-9)
    d.r("vcc", "c", 300.0)
    d.c("c", "out", 0.5e-12)
    d.r("out", "0", 50.0)
    d.analysis, d.watch = ("ac", "vin", 50, 1e8, 1e11), ["out"]
    return d


def jfet_preamp():
    d = Deck("a two-stage JFET preamplifier, 1 kHz")
    d.model("jn", "jfet", type=1.0, vto=-1.2, beta=1.1e-3, rd=20.0, rs=20.0, cgs=5e-12, cgd=3e-12, **{"lambda": 5e-3, "is": 1e-14, "pb": 0.8})
    d.v("vcc", "vcc", "0", ("dc", 18.0))
    d.v("vin", "in", "0", ("sin", 0.0, 20e-3, 1e3), 1.0)
    for k, source in enumerate(("in", "x0")):
        d.c(source, f"g{k}", 100e-9)
        d.r(f"g{k}", "0", 1e6)
        d.x("jn", f"d{k}", f"g{k}", f"s{k}", area=1.0)
        d.r("vcc", f"d{k}", 6.8e3)
        d.r(f"s{k}", "0", 680.0)
        d.c(f"s{k}", "0", 47e-6)
        d.c(f"d{k}", f"x{k}", 1e-6)
        d.r(f"x{k}", "0", 1e5)
    d.analysis, d.watch = ("tran", 10e-6, 20e-3), ["x1", "d0"]
    return d


def relay_flyback():
    d = Deck("a relay coil, its switch and its flyback diode")
    d.model("df", "diode", **{"is": 1e-9, "n": 1.7, "rs": 0.05, "cjo": 20e-12, "tt": 4e-6})
    d.v("vb", "vb", "0", ("dc", 12.0))
    d.v("vc", "ctl", "0", ("pulse", 0.0, 5.0, 1e-3, 1e-6, 1e-6, 20e-3, 50e-3))
    d.l("vb", "a", 0.2)
    d.r("a", "sw", 80.0)
    d.switch("sw", "0", "ctl", "0", 0.05, 1e8, 2.5, 0.5)
    d.x("df", "sw", "vb", area=1.0)
    d.c("sw", "0", 100e-12)
    d.analysis, d.watch = ("tran", 10e-6, 60e-3), ["sw", "a"]
    return d


def active_filter():
    d = Deck("a state variable filter on macromodel opamps")
    d.v("vin", "in", "0", ("sin", 0.0, 1.0, 1.1e3), 1.0)

    def opamp(tag, plus, minus, out):
        d.g("0", f"{tag}p", plus, minus, 2e-4)
        d.r(f"{tag}p", "0", 1e9)
        d.c(f"{tag}p", "0", 30e-12)
        d.e(f"{tag}d", "0", f"{tag}p", "0", 1.0)
        d.r(f"{tag}d", out, 75.0)

    opamp("a", "pa", "ma", "hp"); opamp("b", "0", "mb", "bp"); opamp("c", "0", "mc", "lp")
    d.r("in", "ma", 1e4); d.r("lp", "ma", 1e4); d.r("hp", "ma", 1e4)
    d.r("bp", "pa", 1e5); d.r("pa", "0", 1e4)
    d.r("hp", "mb", 1.59e4); d.c("mb", "bp", 10e-9)
    d.r("bp", "mc", 1.59e4); d.c("mc", "lp", 10e-9)
    d.analysis, d.watch = ("tran", 10e-6, 20e-3), ["hp", "bp", "lp"]
    return d


def bus_package(lines=64):
    d = Deck("64 drivers behind the coupled coils of a package")
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    draw = random.Random(13)
    d.l("vdd", "vdd_die", 0.3e-9, name="s")
    d.c("vdd_die", "0", 100e-12)
    for k in range(lines):
        corners, level = [(0.0, 0.0)], 0.0
        for bit in range(10):
            new, at = 1.2 * draw.randrange(2), 0.4e-9 * (bit + 1)
            corners += [(at - 40e-12, level), (at, new)]
            level = new
        d.v(f"vb{k}", f"b{k}", "0", ("pwl", corners))
        fet(d, "pch", 32, f"d{k}", f"b{k}", "vdd_die", "vdd_die"); fet(d, "nch", 16, f"d{k}", f"b{k}", "0", "0")
        d.l(f"d{k}", f"p{k}", 2e-9, name=str(k))
        d.c(f"p{k}", "0", 2e-12)
        for other in range(max(0, k - 8), k):
            d.k(str(other), str(k), 0.4 / (k - other))
    d.analysis, d.watch = ("tran", 10e-12, 4e-9), [f"p{k}" for k in range(0, lines, 8)] + ["vdd_die"]
    return d


def gan_half_bridge():
    d = Deck("a GaN half bridge on an inductive load")
    d.model("hn", "asmhemt")
    d.v("vin", "vin", "0", ("dc", 48.0))
    d.v("vgl", "gl", "0", ("pulse", -3.0, 3.0, 50e-9, 2e-9, 2e-9, 400e-9, 1e-6))
    d.v("vgh", "gh", "sw", ("pulse", 3.0, -3.0, 30e-9, 2e-9, 2e-9, 440e-9, 1e-6))
    d.x("hn", "vin", "gh", "sw", "0", w=1e-3, l=250e-9)
    d.x("hn", "sw", "gl", "0", "0", w=1e-3, l=250e-9)
    d.l("sw", "out", 4.7e-6)
    d.c("out", "0", 10e-6)
    d.r("out", "0", 5.0)
    d.analysis, d.watch = ("tran", 5e-9, 10e-6), ["sw", "out"]
    return d


def finfet_sram(rows=32, columns=4):
    d = Deck("an array of 128 cells in BSIM-CMG, its default card")
    d.model("nf", "bsimcmg", devtype=1.0)
    d.model("pf", "bsimcmg", devtype=0.0)
    d.v("vdd", "vdd", "0", ("dc", 0.8))
    for y in range(rows):
        d.v(f"vwl{y}", f"wl{y}", "0", ("pulse", 0.0, 0.8, 50e-12, 10e-12, 10e-12, 300e-12, 1e-9) if y == 3 else ("dc", 0.0))
    for x in range(columns):
        for y in range(rows):
            q, n = f"q{x}_{y}", f"n{x}_{y}"
            for a, b in ((q, n), (n, q)):
                d.x("pf", a, b, "vdd", "vdd", l=30e-9, nfin=1.0)
                d.x("nf", a, b, "0", "0", l=30e-9, nfin=2.0)
            d.x("nf", f"bl{x}", f"wl{y}", q, "0", l=30e-9, nfin=1.0)
            d.x("nf", f"br{x}", f"wl{y}", n, "0", l=30e-9, nfin=1.0)
            d.nodesets += [(q, 0.8 * ((x + y) % 2)), (n, 0.8 * (1 - (x + y) % 2))]
        for side in "lr":
            d.r("vdd", f"b{side}{x}", 1e5)
            d.c(f"b{side}{x}", "0", 5e-15)
    d.analysis, d.watch = ("tran", 1e-12, 500e-12), ["bl0", "br0", "q0_3"]
    return d


def opamp_741():
    """The 741 at transistor level, 23 transistors, with a gain of 100: its input swept until the output is held at both rails.
    The circuit is figure 3 of M. Brinson's Qucs tutorial on operational amplifiers (qucs.sourceforge.net, docs/tutorial/opamp.pdf;
    GNU Free Documentation License 1.1 or later), its names T2 to T27 and R1 to R11 kept; the tutorial does not print its cards.
    The cards are of the kind textbooks give for a junction-isolated 40 V process (a vertical npn, a lateral and a substrate pnp),
    written down here from memory of such tables and held against none: only the circuit has a source."""
    d = Deck("a 741 of transistors with a gain of 100")
    d.model("npn", "gummel_poon", type=1.0, **{"is": 5e-15, "bf": 200.0, "br": 2.0, "vaf": 130.0, "rb": 200.0, "rc": 200.0, "re": 2.0, "tf": 0.35e-9, "tr": 400e-9, "cje": 1e-12, "vje": 0.7, "mje": 0.33, "cjc": 0.3e-12, "vjc": 0.55, "mjc": 0.5, "cjs": 3e-12, "vjs": 0.52, "mjs": 0.5})
    d.model("lateral", "gummel_poon", type=-1.0, **{"is": 2e-15, "bf": 50.0, "br": 4.0, "vaf": 50.0, "ikf": 1e-4, "rb": 300.0, "rc": 100.0, "re": 10.0, "tf": 30e-9, "tr": 3e-6, "cje": 0.3e-12, "vje": 0.55, "mje": 0.5, "cjc": 1e-12, "vjc": 0.55, "mjc": 0.5, "cjs": 3e-12, "vjs": 0.52, "mjs": 0.5})
    d.model("substrate", "gummel_poon", type=-1.0, **{"is": 1e-14, "bf": 50.0, "br": 4.0, "vaf": 50.0, "ikf": 1e-3, "rb": 150.0, "rc": 50.0, "re": 2.0, "tf": 20e-9, "tr": 2e-6, "cje": 0.5e-12, "vje": 0.55, "mje": 0.5, "cjc": 2e-12, "vjc": 0.52, "mjc": 0.5})
    # T2 to T27: collector, base, emitter; the substrate of all is the negative rail.
    for line in ("c2 foot e3 lateral 1|in6 plus e3 npn 1|in6 minus e4 npn 1|second foot e4 lateral 1|in6 in6 vcc lateral 1|foot in6 vcc lateral 1|foot bias e8 npn 1|bias bias vee npn 1|c2 pair e11 npn 1|second pair e12 npn 1|"
                 "vcc c2 pair npn 1|b14 b14 vcc lateral 1|drive b14 vcc lateral 3|second guard vee npn 1|vcc second e17 npn 1|drive drive e18 npn 1|low e17 e19 npn 2|guard guard vee npn 1|drive e18 low npn 1|"
                 "vee low e23 substrate 3|vcc drive e24 npn 3|guard e23 out lateral 1|drive e24 out npn 1").split("|"):
        c, b, e, model, area = line.split()
        d.x(model, c, b, e, "vee", area=float(area))
    for a, b, ohms in (("e8", "vee", 3e3), ("e12", "vee", 1e3), ("pair", "vee", 50e3), ("e11", "vee", 1e3), ("b14", "bias", 39e3), ("e17", "vee", 50e3), ("e19", "vee", 50.0), ("guard", "vee", 50e3), ("e18", "low", 40e3),
                       ("e24", "out", 50.0), ("out", "e23", 25.0), ("out", "minus", 100e3), ("minus", "0", 1e3), ("out", "0", 2e3)):
        d.r(a, b, ohms)
    d.c("drive", "second", 30e-12)
    d.v("vcc", "vcc", "0", ("dc", 15.0))
    d.v("vee", "vee", "0", ("dc", -15.0))
    d.v("vin", "plus", "0", ("dc", 0.0), 1.0)
    d.analysis, d.watch = ("dc", "vin", -0.2, 0.2, 0.002), ["out", "drive", "second"]
    return d
