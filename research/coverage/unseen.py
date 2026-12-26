"""Held-out circuits that nobody who tunes has seen: do not read this file while you do, and run them for the final table only.

They are picked by a helper who writes no kernels, from outside this collection, each in place of one that had been used, and are judged by ngspice
47 and its head alone before the engine sees them: `timer_555` on 24 December 2026, `comparator_111` on the 25th for `opamp_741`, which is open since and stands in user.py."""
from deck import Deck


def timer_555():
    """The 555 as Fairchild's data book of 1982 draws it, 24 transistors and two diodes, as an oscillator let go every 50 ms.
    From ngspice 47, examples/p-to-n-examples/555-timer-2.cir (Modified BSD, COPYING), which has it from a public forum
    (electro-tech-online.com, thread 5806); its cards and its own test circuit, without the macromodel that runs beside it."""
    d = Deck("a 555 timer of transistors as an oscillator")
    d.model("qn", "gummel_poon", type=1.0, **{"is": 5.07e-15, "nf": 1.0, "bf": 100.0, "vaf": 161.0, "ikf": 30e-3, "ise": 3.9e-12, "ne": 2.0, "br": 4.0, "nr": 1.0, "var": 16.0, "ikr": 45e-3, "re": 1.03, "rb": 4.12, "rc": 0.412, "xtb": 1.5, "cje": 12.4e-12, "vje": 1.1, "mje": 0.5, "cjc": 4.02e-12, "vjc": 0.3, "mjc": 0.3, "tf": 229e-12, "tr": 959e-12})
    d.model("qp", "gummel_poon", type=-1.0, **{"bf": 20.0, "br": 0.02, "rc": 4.0, "rb": 25.0, "is": 1e-14, "vaf": 50.0, "ne": 2.0, "cje": 12.4e-12, "vje": 1.1, "mje": 0.5, "cjc": 4.02e-12, "vjc": 0.3, "mjc": 0.3, "tf": 229e-12, "tr": 159e-9})
    d.model("da", "diode", rs=40.0, **{"is": 1e-14, "cjo": 1e-12})
    pin = {"0": "0", "32": "trigger", "30": "out", "19": "reset", "23": "control", "33": "trigger", "1": "discharge", "21": "vcc"}
    at = lambda node: pin.get(node, "n" + node)
    for line in ("25 2 3 qp|0 6 3 qp|6 6 8 qp|2 33 5 qn|2 5 17 qn|6 4 17 qn|6 23 4 qn|12 20 10 qp|22 11 12 qp|14 13 12 qp|0 32 11 qp|14 18 13 qp|1 15 0 qn|"
                 "15 19 31 qp|27 20 21 qp|20 20 21 qp|24 25 0 qn|25 22 0 qn|27 24 0 qn|21 29 28 qn|29 27 16 qn|30 26 0 qn|21 28 30 qn|2 2 9 qp").split("|"):
        c, b, e, model = line.split()
        d.x(model, at(c), at(b), at(e), "0", area=1.0)
    for a, b, ohms in (("9", "21", 4.7e3), ("3", "21", 830.0), ("8", "21", 4.7e3), ("10", "21", 1e3), ("14", "0", 1e5), ("22", "0", 1e5), ("17", "0", 1e4), ("18", "23", 5e3), ("18", "0", 5e3), ("21", "23", 5e3),
                       ("20", "31", 5e3), ("25", "27", 4.7e3), ("21", "29", 6.8e3), ("16", "15", 100.0), ("16", "26", 220.0), ("16", "0", 4.7e3), ("28", "30", 3.9e3)):
        d.r(at(a), at(b), ohms)
    d.x("da", at("31"), at("24"), area=1.0)
    d.x("da", at("30"), at("29"), area=1.0)
    d.v("vcc", "vcc", "0", ("dc", 5.0))
    d.v("vreset", "reset", "0", ("pulse", 0.0, 5.0, 1e-6, 1e-6, 1e-6, 30e-3, 50e-3))
    d.r("vcc", "discharge", 1e3)
    d.r("discharge", "trigger", 5e3)
    d.c("trigger", "0", 0.5e-6)
    d.analysis, d.watch = ("tran", 10e-6, 100e-3), ["out", "trigger", "discharge"]
    return d


def comparator_111():
    """The LM111 as its maker draws it, 23 bipolars, a junction FET that starts the bias and two zeners between the inputs: a fast comparator with
    an open collector, its input stepped from 100 mV on one side to 5 mV on the other and back. The circuit is the schematic diagram of Texas Instruments'
    data sheet SNOSBJ1E (LM111-N, May 1999, revised March 2013, page 19), read off the drawing, its names Q1 to Q23 and R1 to R19 kept; Q5 is one
    transistor with two halves there and two here. The sheet prints no cards: these are of the kind textbooks give for a junction-isolated 40 V process,
    from memory and held against no table, so only the circuit has a source."""
    d = Deck("an LM111 comparator of transistors, driven 5 mV over its threshold")
    d.model("npn", "gummel_poon", type=1.0, **{"is": 4e-15, "bf": 180.0, "br": 1.5, "vaf": 120.0, "ikf": 8e-3, "ise": 2e-14, "ne": 1.8, "rb": 180.0, "rc": 120.0, "re": 2.0, "tf": 0.4e-9, "tr": 300e-9, "cje": 0.9e-12, "vje": 0.7, "mje": 0.33,
                                               "cjc": 0.35e-12, "vjc": 0.55, "mjc": 0.45, "cjs": 2.5e-12, "vjs": 0.52, "mjs": 0.5})
    d.model("lateral", "gummel_poon", type=-1.0, **{"is": 2.5e-15, "bf": 45.0, "br": 5.0, "vaf": 45.0, "ikf": 1.5e-4, "ise": 5e-15, "ne": 1.7, "rb": 250.0, "rc": 100.0, "re": 10.0, "tf": 25e-9, "tr": 2e-6, "cje": 0.25e-12, "vje": 0.55, "mje": 0.5,
                                                   "cjc": 0.8e-12, "vjc": 0.55, "mjc": 0.5, "cjs": 2.5e-12, "vjs": 0.52, "mjs": 0.5})
    d.model("substrate", "gummel_poon", type=-1.0, **{"is": 1e-14, "bf": 60.0, "br": 3.0, "vaf": 50.0, "ikf": 1e-3, "rb": 150.0, "rc": 50.0, "re": 2.0, "tf": 15e-9, "tr": 1.5e-6, "cje": 0.5e-12, "vje": 0.55, "mje": 0.5, "cjc": 1.5e-12, "vjc": 0.52, "mjc": 0.5})
    d.model("channel", "jfet", type=1.0, vto=-4.0, beta=5e-5, rd=100.0, rs=100.0, cgs=1e-12, cgd=1e-12, pb=0.6, **{"lambda": 1e-2, "is": 1e-15})
    d.model("zener", "diode", bv=5.0, ibv=1e-4, rs=30.0, cjo=1e-12, tt=5e-9, **{"is": 1e-15})
    # Q1 to Q19 and Q21 to Q23: collector, base, emitter, as the drawing has them; the substrate of all is the negative rail.
    for line in ("vee plus a substrate 1|vee minus b substrate 1|d3 a tail npn 1|d4 b tail npn 1|a share r1 lateral 1|b share r2 lateral 1|vcc vcc e6 npn 1|sum share strobe npn 1|c8 d3 e8 npn 1|sum d4 e8 npn 1|vcc c8 b11 npn 1|"
                 "drive b11 sum lateral 2|vcc drive e12 npn 2|drive drive e13 npn 1|vee out e13 substrate 1|out b15 e15 npn 12|drive e15 0 npn 1|vee vee e17 substrate 1|start e19 e17 npn 1|b11 start e19 npn 1|"
                 "e8 mirror e21 npn 1|mirror b22 vee npn 1|tail mirror e23 npn 1").split("|"):
        c, b, e, model, area = line.split()
        d.x(model, c, b, e, "vee", area=float(area))
    d.x("channel", "vcc", "vee", "start", area=1.0)
    d.x("zener", "clamp", "a", area=1.0)
    d.x("zener", "clamp", "b", area=1.0)
    for a, b, ohms in (("vcc", "r1", 1.3e3), ("vcc", "r2", 1.3e3), ("strobe", "r2", 300.0), ("balance", "r1", 300.0), ("e6", "share", 70.0), ("share", "d3", 1.2e3), ("share", "d4", 1.2e3), ("vcc", "c8", 750.0), ("vcc", "sum", 600.0),
                       ("drive", "e12", 4e3), ("e12", "b15", 130.0), ("b15", "e15", 600.0), ("e15", "0", 4.0), ("b22", "vee", 2e3), ("foot", "b22", 450.0), ("e19", "foot", 400.0), ("foot", "mirror", 60.0), ("e21", "vee", 200.0), ("e23", "vee", 250.0),
                       ("pull", "out", 500.0)):
        d.r(a, b, ohms)
    d.c("balance", "0", 1e-12)
    d.c("out", "0", 5e-12)
    d.v("vcc", "vcc", "0", ("dc", 15.0))
    d.v("vee", "vee", "0", ("dc", -15.0))
    d.v("vpull", "pull", "0", ("dc", 5.0))
    d.v("vminus", "minus", "0", ("dc", 0.0))
    d.v("vin", "plus", "0", ("pulse", -0.1, 0.005, 0.5e-6, 5e-9, 5e-9, 2e-6, 4e-6))
    d.analysis, d.watch = ("tran", 5e-9, 5e-6), ["out", "drive", "c8", "sum"]
    return d
