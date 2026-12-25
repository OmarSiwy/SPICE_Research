#!/usr/bin/env python3
"""Random cards of a transistor model, ours against ngspice: every terminal's current at rest and its capacitive part at 1 MHz.

Usage: python3 -I research/models/transistor_cards.py <circuit-spice> <ngspice 47> <model> <cards> <seed> [always=<name>,...] [without=<name>,...] [smallest=<cards at most>] [apart=<ratio>] [from=<file of .model cards>] [charges] [size=<w>,<l>] [supply=<volts>] [version=<of both>] [second=<another ngspice>]
Models: mos1 mos2 mos3 mos6 mos9 jfet jfet2 mes mesa hfet1 hfet2 gummel_poon vbic13_4t bsim4va bsim4v5 bsim4v6 bsim4v7 bsim3 bsim3v32 bsim3v322 bsim3v31 b3soidd b3soifd bsimsoi. The bipolars are judged by ngspice's head, which mended what release 47 has wrong there.

Every parameter of the level and of its element is there with a chance of 0.1, 0.3 or 0.6 a card, those of `always` in each and never 0, and
those of `without` in none (`binned`: no length, width or product version),
and one in ten of those that may be is given as 0, which is not the same as left out. A card stands at 24 biases and more, both directions of the channel and a bulk a little forward among them, each transistor on
sources of its own; its terminals but one are driven together, each by another share, so a capacitance that is off shows in one current or another. Conductances are not
judged: ours are the slopes of the currents, ngspice's here and there a formula of its own. So 1 MHz counts where no resistance
in series mixes the two, not for level 6, which has no small signal in ngspice, and not for the second JFET's traps and heat with
the channel reversed, where `jfet2acld.c` hands on voltages of one end and slopes of the other. A current over 1 A is judged nowhere: no transistor
carries it, and the exponents are cut at different places. Prints each card that is off by more than `apart` (2e-4), the parameters commoner among those than
among all, and their number. With `charges`, for the SOI models, whose small signal in ngspice is not the slope of its charges, 1 MHz is judged at gate and wafer, and by a ramp in time beside the small signal. With `from`, a card starts as one of the
file's of its kind, whose values are numbers: a third of them is moved by up to 30%, few others come from the table, and its size lies where the file's card holds; what
every card of a kit gives and a draw seldom gives together is then there. `smallest` strikes out of each card that is off, those of `always` aside, whatever it stays off without, and prints what is left, by how often.
"""
import math
import os
import random
import re
import subprocess
import sys
import tempfile
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from typing import NamedTuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # `-I` leaves it out
sys.dont_write_bytecode = True
import card_tables  # noqa: E402

APART = 2e-4
MOST = 1  # ampere
SIZE = {}  # the one width and length a kit's bin holds for
CHARGES = False  # judge 1 MHz by ngspice's charges
CORNERS = {}  # of each card that is off, what its biases have in common
JUDGED = [0, 0]  # the places its ramps agree at, and all
SMALL_SIGNAL = "ac lin 1 1e6 1e6"


def power(low, high):
    return lambda dice: 10 ** dice.uniform(low, high)


def between(low, high):
    return lambda dice: dice.uniform(low, high)


def one(*values):
    return lambda dice: dice.choice(values)


def drawn(table, binned=(), scale=1e-2):
    """The draws of a table of ranges and switches; with `binned`, the length, width and product versions of those names at `scale` of them a micrometer."""
    draw = lambda values: one(*values) if isinstance(values, list) else power(math.log10(values[0]), math.log10(values[1])) if values[0] > 0 and values[1] > 100 * values[0] else between(*values)
    out = {name: draw(values) for name, values in table.items()}
    for name in binned:
        if name in table:
            most = scale * max(map(abs, table[name]))
            out |= {kind + name: seldom(between(-most * part, most * part)) for kind, part in (("l", 1), ("w", 1), ("p", 0.1))}
    return out


def seldom(draw):
    """A draw that is taken one time in ten: a card has a hundred of these."""
    draw.seldom = True
    return draw


JUNCTION = {"rd": power(0, 3), "rs": power(0, 3), "fc": between(0.3, 0.7), "is": power(-16, -12), "pb": between(0.6, 1), "tnom": between(15, 60)}
MOS = JUNCTION | {
    "vto": between(-0.5, 1.5), "gamma": between(0.1, 1.5), "phi": between(0.5, 0.9), "tox": power(-8, -7), "ld": power(-8, -7), "nsub": power(14.5, 17), "nss": power(9, 11),
    "tpg": one(-1, 0, 1), "rsh": power(0, 2), "js": power(-8, -3), "cbd": power(-15, -12), "cbs": power(-15, -12), "cj": power(-5, -3), "cjsw": power(-12, -9),
    "mj": between(0.3, 0.6), "mjsw": between(0.2, 0.5), "cgso": power(-12, -9), "cgdo": power(-12, -9), "cgbo": power(-12, -9), "u0": between(200, 900),
}
SHORT = {"delta": between(0.1, 3), "xj": power(-7, -6), "nfs": power(9, 12), "vmax": power(4, 6)}
THIRD = MOS | SHORT | {
    "kp": power(-6, -4), "eta": power(-2, 0), "theta": power(-2, -0.5), "kappa": power(-2, 0.3), "delvto": between(-0.3, 0.3), "xl": between(-1e-7, 1e-7),
    "wd": power(-8, -7), "xw": between(-1e-7, 1e-7),
}
TEMPERATURE = {"temp": between(-40, 120), "dtemp": between(-20, 40)}
MOS_ELEMENT = TEMPERATURE | {
    "l": power(-6, -4), "w": power(-6, -4), "m": one(2, 3), "ad": power(-12, -9), "as": power(-12, -9), "pd": power(-6, -3), "ps": power(-6, -3), "nrd": power(-1, 1),
    "nrs": power(-1, 1),
}
JFET_ELEMENT = TEMPERATURE | {"area": power(-1, 1), "m": one(2, 3)}
# What ngspice takes at 0 too, and a user may write so.
ZERO = set("""gamma vto cbd cbs cj cjsw js nss lambda lambda0 lambda1 gamma1 sigma kappa theta eta delta nfs vmax xj uexp cgso cgdo cgbo ld delvto wd xl xw ad as pd ps nrd nrs
    cgs cgd cds hfgam lfgam hfeta hfe1 hfe2 hfg1 hfg2 lfg1 lfg2 taug taud xc mxi vst mvst acgam ibd tcv vtotc bex betatce xti""".split())
# Drain, gate, source, bulk of an n channel.
MOS_BIASES = [(vd + vs, vg + vs, vs, 0) for vg in (0.4, 1.1, 1.9, 3.1, 5.2) for vd, vs in ((0.13, 0), (1.7, 0), (5.1, 0), (-1.3, 2.1))]
MOS_BIASES += [(2.3, 1.3, 0, 0.35), (0.4, 3.3, 0, 0.35), (-0.3, 2.7, 0, 0), (0, 2.2, 0, -1.7)]
JFET_BIASES = [(vd, vg, 0) for vg in (-3.3, -2.1, -1.2, -0.6, 0, 0.3) for vd in (0.13, 1.7, 5.1, -0.7)]


# Collector, base, emitter, substrate of an npn: both junctions from cut off to saturation, the substrate's a little forward in the last.
BIPOLAR_BIASES = [(vbe - vbc, vbe, 0, -1) for vbe in (-2.1, -0.4, 0.31, 0.56, 0.68, 0.79) for vbc in (-7.3, -1.9, -0.45, 0.33, 0.62)]
BIPOLAR_BIASES += [(1.2, 0.7, 0.05, 1.5), (0.4, 0.65, 0, 0.8), (3.1, -0.2, 0.1, -4), (-0.6, 0.1, 0, -0.9)]
BIPOLAR = {
    "is": power(-18, -14), "bf": power(1.3, 2.7), "nf": between(0.95, 1.2), "vaf": power(1, 2.3), "ikf": power(-3, 0), "ise": one(1e-16, 1e-14, 1e-12, 20, 700), "ne": between(1.2, 2.5),
    "br": power(-1, 1.3), "nr": between(0.95, 1.2), "var": power(0.5, 1.7), "ikr": power(-4, -1), "isc": one(1e-16, 1e-14, 1e-12, 20, 700), "nc": between(1.2, 2.5), "nkf": between(0.3, 0.9),
    "rb": power(0, 2.7), "irb": power(-6, -3), "rbm": power(-1, 1.5), "re": power(-2, 1), "rc": power(-1, 2),
    "cje": power(-13.5, -11), "vje": between(0.6, 0.95), "mje": between(0.2, 0.5), "tf": power(-11, -9), "xtf": power(-1, 1.5), "vtf": power(0, 1), "itf": power(-3, 0),
    "ptf": between(5, 60), "cjc": power(-13.5, -11), "vjc": between(0.5, 0.95), "mjc": between(0.2, 0.5), "xcjc": between(0.1, 1), "tr": power(-10, -7),
    "cjs": power(-13.5, -11.5), "vjs": between(0.5, 0.95), "mjs": between(0.1, 0.5), "iss": power(-18, -14), "ns": between(0.95, 1.2), "fc": between(0.3, 0.8),
    "eg": between(0.7, 1.25), "xti": between(1, 5), "xtb": between(-0.003, 0.003), "tnom": between(15, 60), "subs": one(1, -1), "tlev": one(0, 1, 3), "tlevc": one(0, 1),
    "ibe": power(-19, -15), "ibc": power(-19, -15), "quasimod": one(0, 1), "rco": power(0, 2), "vo": between(1, 20), "gamma": power(-12, -8), "qco": power(-14, -11),
    "vg": between(1.1, 1.25), "cn": between(1.5, 2.7), "d": between(0.6, 1),
} | {name + "1": between(-3e-3, 3e-3) for name in "tbf tbr tikf tikr tirb tnc tne tnf tnr trb trc tre trm tvaf tvar titf ttf ttr tmje tmjc tmjs tns tis tise tisc tiss".split()} | {
    name + "2": between(-1e-5, 1e-5) for name in "tbf tbr tikf tikr tirb tnc tne tnf tnr trb trc tre trm tvaf tvar titf ttf ttr tmje tmjc tmjs tns tis tise tisc tiss".split()} | {
    name: between(-1e-3, 1e-3) for name in "ctc cte cts tvjc tvje tvjs".split()}
BIPOLAR_ELEMENT = TEMPERATURE | {"area": power(-0.5, 1), "areab": power(-0.5, 1), "areac": power(-0.5, 1), "m": one(2, 3)}
ZERO |= set("""ikf ise ikr isc c2 c4 rb irb rbm re rc cje mje tf xtf vtf itf ptf cjc mjc xcjc tr cjs mjs iss vaf var xtb ibe ibc rco vo gamma qco""".split())


# Drain, gate, source, bulk of a channel of a volt: from under the threshold to on, both directions, the bulk behind and a little forward.
THIN_BIASES = [(vd + vs, vg + vs, vs, vb + vs) for vg in (-0.4, 0.15, 0.45, 0.75, 1.2) for vd, vs, vb in ((0.05, 0, 0), (0.6, 0, -0.4), (1.2, 0, 0), (-0.5, 0.6, -0.6), (0, 0, 0))]
THIN_BIASES += [(1.1, 0.9, 0, 0.35), (0.3, 1.1, 0, -1.2), (1.6, 0, 0, 0), (0.8, -0.8, 0, 0)]
# As far in reverse, where a current of the drain's own must leave the other end; the bulk a little forward there too.
THIN_BIASES += [(0, vg, vd, vb) for vg in (0.45, 0.75, 1.2) for vd, vb in ((1.2, 0), (1.6, -0.4))] + [(0, 0.9, 1.1, 0.35), (0, 0, 1.6, 0)]


HETERO = {
    "rd": power(0, 2), "rs": power(0, 2), "rdi": power(0, 2), "rsi": power(0, 2), "lambda": between(0.01, 0.2), "mu": between(0.02, 0.5), "vs": between(0.7e5, 2e5), "eta": between(1.1, 2), "m": between(1, 4),
    "mc": between(2, 4), "sigma0": between(0.02, 0.15), "vsigmat": between(0.2, 1.2), "vsigma": between(0.05, 0.3), "nmax": power(16, 16.7), "gamma": between(2, 4), "epsi": between(1e-10, 1.2e-10), "del": between(0.02, 0.06),
}
LAYERS = {
    "vto": between(-0.5, 0.5), "di": power(-7.7, -7.1), "deltad": power(-8.7, -8), "delta": between(2, 5), "p": between(0.8, 1.2), "eta1": between(1.5, 2.5), "eta2": between(1.5, 2.5), "d1": power(-7.8, -7.2),
    "d2": power(-7, -6.5), "vt1": between(0.2, 1), "vt2": between(-0.5, 0.5), "kvto": power(-4, -3), "kmu": power(-4, -3), "klambda": power(-4, -3),
}
ELEMENTS = {"mes": {"area": power(-1, 1), "m": one(2, 3)}, "mesa": {"l": power(-6.3, -5.3), "w": power(-5, -4), "dtemp": between(-20, 40), "ts": between(-40, 120), "td": between(-40, 120), "m": one(2, 3)}}
ELEMENTS |= {name: TEMPERATURE | {"l": power(-6.3, -5.3), "w": power(-5, -4), "m": one(2, 3)} for name in ("hfet1", "hfet2")}
HETERO_BIASES = [(vd, vg, 0) for vg in (-1.4, -0.4, 0, 0.3, 0.6, 0.9) for vd in (0.13, 0.8, 2.1, -0.7)]


def both_ways(biases):
    """Each bias a second time with drain and source exchanged, where it is not there yet."""
    return biases + [swapped for swapped in ((source, gate, drain, *rest) for drain, gate, source, *rest in biases if drain != source) if swapped not in biases]


def aside(drain, gate, source, bulk):
    """The bias 1 to 2 mV off where two terminals that may change places or sides are at one voltage: capacitances jump there, and rounding decides the side."""
    drain += 0.002 * (drain == source)
    return drain, gate, source, bulk - 0.0015 * (bulk in (source, drain))


THIN_BIASES = [aside(*bias) for bias in both_ways(THIN_BIASES)]
FREE_BIASES = both_ways(MOS_BIASES + [(0.8, 5.2, 2.1, 0), (2.3, 1.3, 0, 0.35), (0.4, 3.3, 0, 0.35), (0, 3.3, 0.4, 0.35), (-0.3, 2.7, 0, 0), (0, 2.2, 0, -1.7)])


class Model(NamedTuple):
    """A model's two types and the card values that name it; what may be drawn for the card and for its element; the element's letter, its
    terminals, at which volts they stand (of the first type; the other's are the negative ones), and the share of the drive at each. The current
    of the one without a drive is what the others leave."""
    types: tuple
    names: dict
    card: dict
    element: dict
    letter: str
    terminals: str
    biases: list
    drives: tuple
    zero: frozenset = frozenset()  # what may be 0 in place of `ZERO`
    small: bool = True  # whether both programs have a small signal: ngspice has none of level 6


def mos(level, table):
    return Model(("nmos", "pmos"), {"level": level}, table, MOS_ELEMENT, "m", "dgsb", FREE_BIASES, (0.7, 1, 0, 0.4), small=level != 6)


def possibly_none(table):
    """The names whose range holds 0."""
    return frozenset(name for name, values in table.items() if values[0] <= 0 <= values[-1])


def thin(names, table, element, binned, supply=1, small=True, terminals="dgsb"):
    zero = possibly_none(table | element)
    return Model(("nmos", "pmos"), names, drawn(table, binned), drawn(element) | TEMPERATURE, "m", terminals, [tuple(supply * volts for volts in bias) for bias in THIN_BIASES], (0.7, 1, 0, 0.4), zero, small)


def jfet(level, table):
    return Model(("njf", "pjf"), {"level": level}, table, JFET_ELEMENT, "j", "dgs", both_ways(JFET_BIASES), (0.7, 1, 0))


def hetero(kind, types, level, table):
    """A MESFET or HFET. An HFET1 is judged at rest alone: a p type's threshold changes its sign with every analysis of a run (`hfettemp.c:52`)."""
    return Model(types, {"level": level}, table, ELEMENTS[kind], "z", "dgs", both_ways([(drain, 0.45 if kind == "mesa" and gate == 0.9 else gate, source) for drain, gate, source in HETERO_BIASES]),  # over it ngspice divides a MESA's charge by nothing
                 (0.7, 1, 0), ZERO - {"gamma", "delta", "eta"}, kind != "hfet1")


MODELS = {
    "mos1": mos(1, MOS | {"kp": power(-6, -4), "lambda": power(-3, -1)}),
    "mos2": mos(2, MOS | SHORT | {"kp": power(-6, -4), "lambda": power(-3, -1), "uexp": between(0.05, 0.5), "ucrit": power(3, 5), "neff": between(0.5, 10)}),
    "mos3": mos(3, THIRD),
    "mos6": mos(6, MOS | {
        "kv": between(1, 4), "nv": between(0.4, 1), "kc": power(-6, -4), "nc": between(0.5, 1.5), "gamma1": power(-3, -1), "sigma": power(-3, -1), "lambda": power(-3, -1),
        "lambda0": power(-3, -1), "lambda1": power(-3, -1),
    }),
    "mos9": mos(9, THIRD),
    "jfet": jfet(1, JUNCTION | {
        "vto": between(-3, -0.3), "beta": power(-5, -2), "lambda": power(-3, -1), "b": between(0.3, 1.5), "n": between(1, 2), "cgs": power(-14, -11), "cgd": power(-14, -11),
        "tcv": power(-4, -3), "vtotc": power(-4, -3), "bex": between(-2, 0), "betatce": between(-0.5, 0.5), "xti": between(1, 4), "eg": between(0.7, 1.2),
    }),
    "jfet2": jfet(2, JUNCTION | {
        "vto": between(-3, -0.3), "beta": power(-5, -2), "lambda": power(-3, -1), "p": between(1.5, 3), "q": between(1.5, 2.5), "z": between(0.5, 1.5), "xi": power(1, 3),
        "mxi": power(-2, 0), "delta": power(-3, -1), "vst": power(-2, -0.5), "mvst": power(-2, 0), "n": between(1, 2), "cgs": power(-14, -11), "cgd": power(-14, -11),
        "cds": power(-14, -12), "ibd": power(-14, -10), "vbd": between(0.5, 2), "lfgam": power(-3, -1), "lfg1": power(-3, -2), "lfg2": power(-3, -2), "hfgam": power(-3, -1),
        "hfg1": power(-3, -2), "hfg2": power(-3, -2), "hfeta": power(-3, -1), "hfe1": power(-3, -2), "hfe2": power(-3, -2), "taug": power(-9, -6), "taud": power(-9, -6),
        "xc": between(0, 1), "acgam": power(-3, -1),
    }),
    "mes": hetero("mes", ("nmf", "pmf"), 1, {name: JUNCTION[name] for name in ("rd", "rs", "fc", "is", "pb")} | {
        "vto": between(-3, -0.3), "beta": power(-4, -2), "b": between(0.1, 1), "alpha": between(1, 4), "lambda": power(-3, -1), "cgs": power(-14, -11), "cgd": power(-14, -11),
    }),
    # Its level is drawn too: Shur's model for a uniform channel, a two-layer or delta-doped one, and a unified one.
    "mesa": hetero("mesa", ("nmf", "nmf"), 2, HETERO | {
        "level": one(2, 3, 4), "vto": between(-2, -0.3), "beta": power(-3, -1.5), "tc": power(-3, -1), "alpha": power(-3, -1), "theta": power(-3, -1), "n": between(1, 1.5), "ri": power(0, 2),
        "rf": power(0, 2), "ks": power(-3, -1), "vsg": power(-2, 0), "ag": power(-2, 0), "d": power(-7.2, -6.7), "nd": power(23, 23.6), "du": power(-7.7, -7.2), "ndu": power(21.5, 22.5),
        "th": power(-8.3, -7.7), "ndelta": power(24.5, 25), "delta": between(3, 6), "cas": between(0.5, 1.5), "cbs": between(0.5, 1.5), "phib": between(0.4, 0.6), "phib1": power(-5, -4),
        "astar": power(4.3, 4.9), "ggr": power(1, 2), "xchi": between(0.02, 0.05), "rtc1": power(-4, -3), "rtc2": power(-7, -6), "tvto": power(-4, -3), "tlambda": between(300, 3000),
        "teta0": between(300, 3000), "teta1": power(-4, -3), "tmu": between(0, 100), "xtm0": between(0, 1), "xtm1": between(0, 1), "xtm2": between(0, 1), "zeta": between(0.8, 1.2),
        "mu1": power(-4, -2), "mu2": power(-4, -2), "lambdahf": power(-3, -1), "tf": between(0, 60), "flo": power(5, 7), "delfo": power(4, 6),
    }),
    "hfet1": hetero("hfet1", ("nhfet", "phfet"), 5, HETERO | LAYERS | {
        "rgs": power(1, 3), "rgd": power(1, 3), "js1d": power(-2, 1), "js1s": power(-2, 1), "js2d": power(5, 7), "js2s": power(5, 7), "m1d": between(1.1, 1.5), "m1s": between(1.1, 1.5),
        "m2d": between(5, 8), "m2s": between(5, 8), "ggr": power(1, 2), "astar": power(4.3, 4.9), "phib": between(0.4, 0.6), "talpha": between(800, 1600), "mt1": between(2, 5), "mt2": between(7, 12),
        "ck1": between(0.5, 1.5), "ck2": power(-2, 0), "cm1": between(2, 4), "cm2": power(-2, 0), "cm3": between(0.1, 0.3), "a1": power(-2, 0), "a2": power(-2, 0), "mv1": between(2, 4),
        "cds": power(-15, -13), "gatemod": one(0, 1), "tf": between(0, 60),
    }),
    "hfet2": hetero("hfet2", ("nhfet", "phfet"), 6, HETERO | LAYERS | {"n": between(1, 6), "js": power(-4, 0), "ggr": power(-4, 1), "cf": power(-15, -13), "knmax": power(12, 14)}),
    "gummel_poon": Model(("npn", "pnp"), {}, BIPOLAR, BIPOLAR_ELEMENT, "q", "cbes", BIPOLAR_BIASES, (0.7, 1, 0, 0.4)),
    "vbic13_4t": Model(("npn", "pnp"), {"level": 4}, drawn(card_tables.VBIC), drawn(card_tables.VBIC_ELEMENT) | TEMPERATURE, "q", "cbes", BIPOLAR_BIASES, (0.7, 1, 0, 0.4), possibly_none(card_tables.VBIC)),
    "bsim4va": thin({"level": 14, "version": 4.8}, card_tables.BSIM4, card_tables.BSIM4_ELEMENT, card_tables.BSIM4_BINNED),
    **{f"bsim4v{digit}": thin({"level": 14, "version": f"4.{digit}"}, *({name: value for name, value in table.items() if name not in later} for table in (card_tables.BSIM4, card_tables.BSIM4_ELEMENT)), card_tables.BSIM4_BINNED)
       for digit, later in card_tables.BSIM4_LATER.items()},
    # The fourth terminal is the wafer behind the oxide; the body floats.
    **{kind: thin(names, table, card_tables.SOI_ELEMENT, binned, 1.5, terminals="dgse") for kind, names, table, binned in (
        ("b3soidd", {"level": 56}, card_tables.B3SOI, card_tables.B3SOI_BINNED), ("b3soifd", {"level": 55}, card_tables.B3SOI, card_tables.B3SOI_BINNED),
        ("bsimsoi", {"level": 10}, card_tables.BSIMSOI, card_tables.BSIMSOI_BINNED))},
    **{kind: thin({"level": 8, "version": version}, *({name: value for name, value in table.items() if version != "3.1" or name not in card_tables.BSIM3_SINCE_3_2} for table in (card_tables.BSIM3, card_tables.BSIM3_ELEMENT)), card_tables.BSIM3_BINNED, 2.5)
       for kind, version in (("bsim3", "3.3.0"), ("bsim3v32", "3.2.4"), ("bsim3v322", "3.2.2"), ("bsim3v31", "3.1"))},
}


def written(path):
    """The `.model` cards of a file: type, and the values that are numbers; a line `* w = 1 um, l = 0.5 um` before a card is its one size."""
    suffix = {"t": 1e12, "g": 1e9, "meg": 1e6, "k": 1e3, "m": 1e-3, "u": 1e-6, "n": 1e-9, "p": 1e-12, "f": 1e-15}
    lines = re.sub(r"\n[ \t]*\+", " ", re.sub(r"(?m)^[ \t]*\*.*\n|[$;].*", "", open(path, errors="replace").read())).lower().split("\n")
    out = []
    sizes = re.findall(r"(?m)^\* w = ([\d.]+) um, l = ([\d.]+) um\s*\n", open(path, errors="replace").read())
    for words in (line.replace("(", " ").replace(")", " ").split(None, 3) for line in lines if line.strip().startswith(".model")):
        if len(words) == 4:
            pairs = re.findall(r"(\w+)\s*=\s*([-+]?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?)(meg|[tgkmunpf])?\w*(?=\s|$)", words[3])
            out.append((words[2], {name: float(value) * suffix.get(unit, 1) for name, value, unit in pairs}))
    if len(sizes) == len(out):
        for (_, values), (width, length) in zip(out, sizes):
            for side, value in ("w", width), ("l", length):
                values[side + "min"] = values[side + "max"] = float(value) * 1e-6
    return out


def moved(dice, of, base):
    """The values of a card of a file, a third of them moved, with a few of the table's beside; and the sizes it holds for."""
    fixed = {"level", "version", "type", "tref", "lmin", "lmax", "wmin", "wmax", *of.names, *"lint wint ll lw lwl wl ww wwl lln lwn wln wwn xl xw binunit".split()}  # the size its bins are of
    model = {name: value for name, value in base.items() if name not in of.names}
    for name, draw in of.card.items():
        if hasattr(draw, "seldom"):
            continue  # a kit's length and width versions move with their parameter
        if name in fixed:
            continue
        if name in model:
            if isinstance(of.card[name](random.Random(0)), int):
                model[name] = draw(dice) if dice.random() < 0.1 else model[name]
            elif dice.random() < 1 / 3:
                factor = dice.uniform(0.7, 1.3)
                for one_of in (name, *(kind + name for kind in "lwp")):  # they all but cancel at some sizes: what acts is moved, not its first part
                    if one_of in model:
                        model[one_of] *= factor
        elif dice.random() < 0.03:
            model[name] = draw(dice)
    return model, {side: (base[side + "min"], base[side + "max"]) for side in "lw" if base.get(side + "min") and base.get(side + "max")}


def card(kind, seed, number, always, never, given=(), started=None):
    """The model's type and values and the element's of card `number`; `started` takes the values it began with."""
    dice = random.Random(seed * 100000 + number)
    chance = dice.choice((0.1, 0.3, 0.6))
    of = MODELS[kind]
    if len(of.card) > 150:
        chance /= 4  # of hundreds, or no card is like a user's
    model, element = ({name: 0 if name in (of.zero or ZERO) and dice.random() < 0.1 and name not in always else draw(dice) for name, draw in values.items() if dice.random() < chance * (0.1 if hasattr(draw, "seldom") else 1) or name in always} for values in (of.card, of.element))
    down = dice.random() < 0.5
    bases = [base for channel, base in given if channel == of.types[down]]
    if bases:
        base = dice.choice(bases)
        model, sizes = moved(dice, of, base)
        if started is not None:
            started[number] = {name: base[name] for name in model if name in base}
        for side, (least, most) in sizes.items() if not SIZE else ():
            element[side] = least if least == most else power(math.log10(1.001 * least), math.log10(min(0.999 * most, 20 * least)))(dice)
        element |= SIZE
    for name in ("vto", "vth0"):
        if down and not bases and of.letter == "m" and name in model:
            model[name] = -model[name]
    if kind == "mos2" and model.get("vmax") and not model.get("nfs"):
        model["nfs"] = 1e10  # without it ngspice's current jumps at 0 V under the threshold, which is not followed (docs/DECISIONS.md M13)
    if {"ad", "as", "pd", "ps"} <= set(of.element) and dice.random() < 0.2:  # a junction at one end alone, as where two transistors share one
        bare, whole = dice.choice(("sd", "ds"))
        element |= {"a" + bare: 0, "p" + bare: 0, "a" + whole: of.element["a" + whole](dice), "p" + whole: of.element["p" + whole](dice)}
    if kind == "bsim3v31":  # under the channel's width the first transistor of ngspice's list alone gets a sidewall (`b3v1ld.c`)
        element |= {side: 2.2 * element.get("w", 5e-6) for side in ("pd", "ps")}
    if "binned" in never and not bases:  # a kit's are what makes it its card
        never = {*never, *(name for name, draw in of.card.items() if hasattr(draw, "seldom"))}
    if kind == "vbic13_4t" and model.get("avc1"):
        model.setdefault("avc2", 18)  # without it the avalanche multiplies by more than two from a volt on
    kept = lambda values: {name: value for name, value in values.items() if name not in never}
    return of.types[down], of.names | kept(model), kept(element)


def spelled(values, digits=6):
    return " ".join(f"{name}={value}" if isinstance(value, str) else f"{name}={value:.{digits}g}" for name, value in values.items())


def deck(kind, cards, tail):
    """One transistor a card and bias, each on sources of its own."""
    lines, of = [f"* random {kind}"], MODELS[kind]
    for number, (channel, model, element) in cards.items():
        lines.append(f".model m{number} {channel}({spelled(model)})")
        sign = -1 if channel == of.types[1] else 1
        for at, volts in enumerate(of.biases):
            here = f"{number}_{at}"
            for terminal, value, drive in zip(of.terminals, volts, of.drives):
                lines.append(f"v{terminal}{here} {terminal}{here} 0 dc {sign * value} ac {drive}")
            nodes = " ".join(terminal + here for terminal in of.terminals)
            # b3soi*temp.c gives the body's leakage floor to the first transistor of each size alone, so each here has a width of its own.
            alone = {"w": f"{element.get('w', 5e-6) * (1 + 1e-9 * at):.12g}"} if kind.startswith("b3soi") else {}
            lines.append(f"{of.letter}{here} {nodes} m{number} {spelled(element | alone)}")
    # `b3v1ld.c` counts gmin twice at the bulk.
    return "\n".join([*lines, f".options reltol=1e-7 abstol=1e-16 vntol=1e-10 gmin={'1e-18' if kind == 'bsim3v31' else '1e-15'}", *tail, ".end", ""])


def places(kind, number):
    of = MODELS[kind]
    return [f"v{terminal}{number}_{at}" for at in range(len(of.biases)) for terminal in of.terminals]


def purely(kind, model):
    """Whether the part out of phase is the capacitances' alone."""
    return MODELS[kind].small and kind != "vbic13_4t" and bare(model)


def bare(model):
    """Whether no resistance of the card stands in series, so that a current is a function of the volts given alone."""
    return not {"rd", "rs", "rsh", "rb", "rc", "re", "rco", "rg", "rgs", "rgd", "rdi", "rsi", "ri", "rf", "rdsmod", "rgatemod", "rbodymod"} & {name for name, value in model.items() if value}


def ngspice(program, kind, folder, cards):
    """Per card its currents at rest and at 1 MHz; None where it did not converge, one card for all."""
    wrote = lambda name, number: os.path.join(folder, f"{name}{number}")
    save = lambda name: [f"wrdata {wrote(name, number)} " + " ".join(f"i({place})" for place in places(kind, number)) for number in cards]
    path = os.path.join(folder, "theirs.cir")
    with open(path, "w") as file:
        file.write(deck(kind, cards, [".control", "option numdgt=12", "set wr_singlescale", "op", *save("rest"), *([SMALL_SIGNAL] if MODELS[kind].small else []), *save("small"), "quit", ".endc"]))
    try:  # a card whose current is no number keeps it stepping its sources for minutes, where a batch takes one second
        subprocess.run([program, "-b", path], capture_output=True, timeout=30, cwd=folder)  # the SOI models write a log where they stand
    except subprocess.TimeoutExpired:
        return None
    if not all(os.path.exists(wrote(name, number)) for name in ("rest", "small") for number in cards):
        return None
    out = {}
    for number in cards:
        rest, small = ([float(word) for word in open(wrote(name, number)).read().split()][1:] for name in ("rest", "small"))
        out[number] = rest, small[1::2]
    return out


def by_charge(program, kind, folder, number, one_card):
    """The 1 MHz currents from two short ramps in ngspice, so by its charges and not by its slopes; one deck a bias, for one that does not
    converge stops all. Of the SOI models gate and wafer, which carry no direct current: two heights and the line through them to none, and no
    answer where they are over 1% apart. The floating body of b3soidd converges only on a coarse one: that judges to some 3e-3, 10 uV to 2e-4.
    Of BSIM3 every terminal: one height in 1 fs and in 0.1 fs, whose difference leaves out what a resistance and the current at rest give."""
    out, of = {}, MODELS[kind]
    sign = -1 if one_card[0] == of.types[1] else 1  # at vds of 0 the ramp opens the channel forward, as the small signal takes it
    ramps = ((1e-11, 1e-3), (1e-11, 3e-3)) if kind == "b3soidd" else ((1e-12, 1e-5), (1e-12, 3e-5)) if kind == "b3soifd" else ((1e-15, 1e-7), (1e-16, 1e-7))
    by_time = ramps[0][1] == ramps[1][1]
    whole = deck(kind, {number: one_card}, []).split("\n")
    for at in range(len(of.biases)):
        width = len(of.terminals)
        names, slopes = [place for place in places(kind, number)[at * width:at * width + width] if by_time or place[1] in "ge"], []
        for ramp, height in ramps:
            lines = [line for line in whole if not line.startswith(("v", of.letter)) or line.split()[0].endswith(f"_{at}")]
            for row, line in enumerate(lines):
                if line.startswith("v"):
                    name, plus, minus, _, rest, _, drive = line.split()
                    lines[row] = f"{name} {plus} {minus} pwl(0 {rest} {ramp} {float(rest) + sign * float(drive) * height!r})"
            path, wrote = os.path.join(folder, "ramp.cir"), os.path.join(folder, "ramp")
            with open(path, "w") as file:
                file.write("\n".join([*lines[:-2], ".options method=gear maxord=1", ".control", "option numdgt=14", "set wr_singlescale", f"tran {ramp / 10} {ramp} 0 {ramp / 10}", f"wrdata {wrote} " + " ".join(f"i({name})" for name in names), "quit", ".endc", ".end", ""]))
            if os.path.exists(wrote):
                os.remove(wrote)
            subprocess.run([program, "-b", path], capture_output=True, timeout=60, cwd=folder)
            last = open(wrote).read().strip().split("\n")[-1].split() if os.path.exists(wrote) else ["0"]
            if float(last[0]) >= 0.999 * ramp:
                slopes.append([sign * float(word) * (1 if by_time else ramp / height) for word in last[1:]])
        if len(slopes) == 2 and by_time:
            rate = ramps[1][1] / ramps[1][0] - ramps[0][1] / ramps[0][0]  # volts a second
            out |= {name: 2e6 * math.pi * (fast - slow) / rate for name, slow, fast in zip(names, *slopes)}
        elif len(slopes) == 2:
            out |= {name: 2e6 * math.pi * (3 * low - high) / 2 for name, low, high in zip(names, *slopes) if abs(low - high) <= 1e-2 * abs(low)}
    return out


def ours(program, kind, folder, cards):
    """The same of the core."""
    read = []
    for analysis in ("op", SMALL_SIGNAL if MODELS[kind].small else "op"):
        path, answers = os.path.join(folder, "ours.cir"), os.path.join(folder, analysis.split()[0] + ".csv")
        with open(path, "w") as file:
            file.write(deck(kind, cards, ["." + analysis]))
        said = subprocess.run([program, path, "out=" + answers, "threads=1"], capture_output=True, text=True, timeout=300)
        if "NOT COMPLETE" in said.stdout + said.stderr:  # what it wrote then is zeros
            return None
        written = [line.strip().split(",") for line in open(answers)] if os.path.exists(answers) else []
        if len(written) < 2:
            return None
        names, row = written[:2]
        read.append(dict(zip(names, map(float, row))))
    return {number: ([read[0][f"i({place})"] for place in places(kind, number)], [read[1].get(f"i({place})_im", 0) for place in places(kind, number)]) for number in cards}


def apart(theirs, mine, floor):
    if mine != mine:
        return 1
    return 0 if abs(theirs - mine) <= floor else abs(theirs - mine) / max(abs(theirs), abs(mine))


def compare(programs, kind, cards):
    """The cards that are off, and those one of the two programs has no answer for."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        theirs, mine = ngspice(programs[1], kind, folder, cards), ours(programs[0], kind, folder, cards)
        charged = {number: by_charge(programs[1], kind, folder, number, one_card) for number, one_card in cards.items()} if CHARGES and theirs and mine else {}
    if not theirs or not mine:
        if len(cards) == 1:
            return [], [(number, "ours" if theirs else "ngspice") for number in cards]
        names = list(cards)
        halves = [compare(programs, kind, {number: cards[number] for number in part}) for part in (names[:len(names) // 2], names[len(names) // 2:])]
        return halves[0][0] + halves[1][0], halves[0][1] + halves[1][1]
    off, silent = [], []
    JUDGED[0] += sum(map(len, charged.values()))
    JUDGED[1] += len(charged) * sum(kind.startswith("bsim3") or place[1] in "ge" for place in places(kind, 0))
    for number in cards:
        if any(value != value for part in theirs[number] for value in part):
            silent.append((number, "ngspice"))
            continue
        worst, corner = (0,), set()
        forward = [bias[0] >= bias[2] for bias in MODELS[kind].biases]
        for which, where, floor in ((0, "at rest", 1e-16 if bare(cards[number][1]) and kind != "vbic13_4t" else 2e-13), (1, "at 1 MHz", 1e-17))[:1 + purely(kind, cards[number][1])]:
            first, second = theirs[number][which], mine[number][which]
            if which and CHARGES:  # where the ramps agree, and the nearer of ngspice's two answers: its slopes are not all its charges', its transient jumps where the body does not converge
                first = [min(value, charged[number][place], key=lambda answer: abs(answer - own)) if place in charged[number] else own for place, value, own in zip(places(kind, number), first, second)]
            width = len(first) // len(MODELS[kind].biases)  # of one transistor: what is left of larger ones is no more certain than they are
            # By ramps to 1e-7: over 1 uV they are off in proportion to their height, and under it ngspice's difference of two charges scatters.
            # Nor than what its currents at rest miss of a sum of nothing: 3e-15 A in `b3v1ld.c`, which has gmin twice at one end, 1e-13 across VBIC's own 0.1 ohm.
            miss = [0 if which else 2 * abs(sum(first[at - at % width:at - at % width + width])) for at in range(len(first))]
            least = [max(floor, astray, (1e-7 if which and CHARGES else 1e-9) * max(map(abs, first[at - at % width:at - at % width + width]))) for at, astray in enumerate(miss)]
            # A reversed HFET gets the voltage of the wrong end in ngspice (`hfetload.c`: `vds>0?vgs:vgd` after `vds=-vds`).
            lagging = kind in ("hfet1", "hfet2") or which and {"taug", "taud"} & set(cards[number][1])
            rows = [(apart(a, b, floor), where, place, a, b) for place, a, b, floor in zip(places(kind, number), first, second, least) if (not lagging or forward[int(place.split("_")[1])]) and max(abs(a), abs(b)) < MOST]
            worst = max(worst, *rows, key=lambda row: row[0])
            corner |= {int(place.split("_")[1]) for much, _, place, _, _ in rows if much > APART}
        if worst[0] > APART:
            off.append((number, *worst))
            CORNERS[number] = named(MODELS[kind].biases, corner)
    return off, silent


def named(biases, off):
    """What the biases a card is off at have in common, and not all of the grid."""
    asks = {
        "drain below source": lambda d, g, s, *_: d < s, "drain at source": lambda d, g, s, *_: d == s, "drain above source": lambda d, g, s, *_: d > s,
        "gate below 0.4 of the highest": lambda d, g, s, *_: g - min(d, s) < 0.4 * max(bias[1] for bias in biases),
        "fourth terminal forward": lambda d, g, s, *b: b and b[0] > min(d, s),
    }
    return ", ".join(name for name, ask in asks.items() if all(ask(*biases[at]) for at in off))


def smallest(programs, kind, whole, always, start):
    """The card without all that it stays off without, those of `always` aside; what `start` has goes back to its value there."""
    channel, model, element = whole
    fixed = MODELS[kind].names
    along = lambda name: start and name in start and name[0] in "lwp" and name[1:] in start  # goes where its parameter goes
    every = [(where, name) for where, values in (("card", model), ("element", element)) for name in values if name not in fixed and (where == "element" or start.get(name) != values[name] and not along(name))]
    kept, left = [pair for pair in every if pair[1] in always], [pair for pair in every if pair[1] not in always]
    of = lambda names: (channel, fixed | start | {name: value for name, value in model.items() if ("card", name[1:] if along(name) else name) in names}, {name: value for name, value in element.items() if ("element", name) in names})
    size = max(1, len(left) // 2)
    while True:
        at = 0
        while at < len(left):
            fewer = left[:at] + left[at + size:]
            if compare(programs, kind, {0: of(kept + fewer)})[0]:
                left = fewer
            else:
                at += size
        if size == 1:
            return of(kept + left)
        size //= 2


def main():
    lists = {word.partition("=")[0]: word.partition("=")[2].split(",") for word in sys.argv[6:]}
    if len(sys.argv) < 6 or sys.argv[3] not in MODELS or set(lists) - {"always", "without", "smallest", "apart", "from", "charges", "size", "supply", "version", "second"}:
        sys.stderr.write(__doc__)
        return 2
    global APART, CHARGES
    APART, CHARGES = float(lists.get("apart", [APART])[0]), "charges" in lists
    SIZE.update(zip("wl", map(float, lists.get("size", ()))))
    kind = sys.argv[3]
    if "version" in lists:
        MODELS[kind].names["version"] = lists["version"][0]
    if "supply" in lists:  # in place of the 1.2 V of the thin grid
        MODELS[kind] = MODELS[kind]._replace(biases=[tuple(float(lists["supply"][0]) / 1.2 * volts for volts in bias) for bias in THIN_BIASES])
    programs, kind, count, seed = [os.path.abspath(program) for program in sys.argv[1:3]], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
    given = written(lists["from"][0]) if "from" in lists else ()
    started = {}
    cards = {number: card(kind, seed, number, lists.get("always", ()), lists.get("without", ()), given, started) for number in range(count)}
    parts = [{number: cards[number] for number in range(first, min(first + 10, count))} for first in range(0, count, 10)]
    with ThreadPoolExecutor(8) as crew:
        judged = list(crew.map(lambda part: compare(programs, kind, part), parts))
    off, silent = ([row for part in judged for row in part[which]] for which in (0, 1))
    if "second" in lists:  # a fault of the first ngspice alone, which the second has mended, is not ours
        with ThreadPoolExecutor(8) as crew:
            still = {row[0] for part in crew.map(lambda row: compare((programs[0], os.path.abspath(lists["second"][0])), kind, {row[0]: cards[row[0]]})[0], off) for row in part}
        print(f"{len(off) - len(still)} of {len(off)} agree with the second ngspice")
        off = [row for row in off if row[0] in still]
    given = lambda number: {name for name in (*cards[number][1], *cards[number][2]) if name != "level"}
    for number, much, where, place, theirs, mine in off:
        print(f"{number}: {much:.1e} {where}, {place}: ngspice {theirs:.6g}, ours {mine:.6g} | {cards[number][0]} {' '.join(sorted(given(number)))}")
    if off:
        share = lambda numbers, name: sum(name in given(number) for number in numbers) / len(numbers)
        lift = sorted(((share([row[0] for row in off], name) - share(cards, name), name) for name in set().union(*map(given, cards))), reverse=True)
        print("commoner among them:", ", ".join(f"{name} +{more:.2f}" for more, name in lift[:6]))
    if "smallest" in lists:
        with ThreadPoolExecutor(8) as crew:
            struck = list(crew.map(lambda row: (smallest(programs, kind, cards[row[0]], lists.get("always", ()), started.get(row[0], {})), started.get(row[0], {})), off[:int(lists["smallest"][0])]))
        sets = defaultdict(list)
        for row, ((channel, model, element), start) in zip(off, struck):
            model = {name: value for name, value in model.items() if start.get(name) != value and not (name in start and name[0] in "lwp" and name[1:] in start)}
            sets[" ".join([*sorted(set(model) - set(MODELS[kind].names)), *(name + "=" for name in sorted(element))]) + (f" ({CORNERS[row[0]]})" if CORNERS[row[0]] else "")].append((row[0], channel, model, element))
        for names, found in sorted(sets.items(), key=lambda pair: -len(pair[1])):
            number, channel, model, element = found[0]
            print(f"  {len(found):3} with {names or 'nothing'}: {number} {channel} " + spelled(model | element, 4))
    if CHARGES:
        print(f"1 MHz judged at {JUDGED[0]} of {JUDGED[1]} places")
    without = lambda who: sum(row[1] == who for row in silent)
    print(f"{kind}: {len(off)} of {count} cards off by more than {APART}; without an answer: {without('ngspice')} of ngspice's, {without('ours')} of ours {[row[0] for row in silent][:12]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
