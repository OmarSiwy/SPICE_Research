"""Held-out circuits that nobody who tunes has seen: do not read this file while you do, and run them for the final table only.

They were picked on 24 December 2026 in place of `vreg` and `gilbert_mixer`, which had been used, by a helper who writes no
kernels, from outside this collection, and were judged by ngspice 47 alone: the engine has not run them."""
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
