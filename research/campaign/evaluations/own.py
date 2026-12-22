#!/usr/bin/env python3
"""The testbed's runner with the 10,000-transistor decks beside the shared cases.

    TESTBED_DATA=<own folder> python3 own.py make [all | <case> ...]    decks, ngspice's answers, fine references: the attacks, or all
    TESTBED_DATA=<own folder> python3 own.py bound <args>    testbed/bound.py
    TESTBED_DATA=<own folder> python3 own.py <args>          testbed/run.py, any arguments

TESTBED_DATA holds links to the shared data and its own build folder, so that batches do not build into each other.
The big decks and their references are those the `iterations` batch made (research/campaign/iterations/own.py make).
"""
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import cases  # noqa: E402
import compare  # noqa: E402  (cases.py puts its folder on the path)

def inverters(d, count, first="in", load=0.0, vdd="vdd"):
    previous = first
    for k in range(count):
        d.inverter(previous, f"o{k}", vdd=vdd)
        if load:
            d.c(f"o{k}", "0", load)
        previous = f"o{k}"


def sleeper():
    """Eight inverters that sleep for 4 ns while their supply creeps by 40 mV, then meet an edge of 2 ps."""
    d = compare.Description()
    d.vpulse("vdd", "vdd", "0", compare.SUPPLY, compare.SUPPLY - .04, .1e-9, 3.8e-9, 1e-12, 1e-9, 20e-9)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, 4e-9, 2e-12, 2e-12, .5e-9, 20e-9)
    inverters(d, 8)
    return compare.with_analysis(d, ("tran", 10e-12, 5e-9))


def latch():
    """Two latches let go 2 mV and 0.2 mV from their balance: the answer grows out of what the first iterates leave."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vsh", "sh", "0", compare.SUPPLY, 0.0, .3e-9, 20e-12, 20e-12, 20e-9, 40e-9)
    for k, offset in enumerate((2e-3, .2e-3)):
        a, b, m = f"a{k}", f"b{k}", f"m{k}"
        d.inverter(a, b)
        d.inverter(b, a)
        d.vdc(f"vo{k}", f"s{k}", "0", .55 + offset)
        d.vdc(f"vp{k}", m, "0", .55)
        d.m("nch", 3.2, a, "sh", f"s{k}", "0")
        d.m("nch", 3.2, b, "sh", m, "0")
        d.c(a, "0", 2e-15)
        d.c(b, "0", 2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


def crossing():
    """Pass transistors between two capacitors driven against each other: Vds changes its sign eight times, and a held node
    waits 3 ns on its leakage."""
    d = compare.Description()
    d.vdc("von", "on", "0", compare.SUPPLY)
    d.vpulse("va", "a", "0", .2, .7, .05e-9, .3e-9, .3e-9, .2e-9, 1e-9)
    d.vpulse("vb", "b", "0", .7, .2, .15e-9, .3e-9, .3e-9, .2e-9, 1e-9)
    d.vpulse("vg", "g", "0", compare.SUPPLY, 0.0, 1e-9, 5e-12, 5e-12, 20e-9, 40e-9)
    for k, (gate, w) in enumerate((("on", .4), ("on", 1.6), ("g", .8))):
        d.r("a", f"x{k}", 2e3)
        d.r("b", f"y{k}", 2e3)
        d.m("nch", w, f"x{k}", gate, f"y{k}", "0")
        d.c(f"y{k}", "0", 5e-15)
        d.m("nch", .8, f"y{k}", "g", f"h{k}", "0")
        d.c(f"h{k}", "0", 2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


def snap():
    """Gates that go from cut-off to strong inversion in 0.2 ps, into loads that hardly move meanwhile; pulses of 3 ps,
    so that the step falls to femtoseconds again and again."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, .1e-9, .2e-12, .2e-12, 3e-12, .1e-9)
    for k, load in enumerate((1e-15, 10e-15, 50e-15)):
        d.inverter("in", f"o{k}")
        d.c(f"o{k}", "0", load)
        d.inverter(f"o{k}", f"p{k}")
    return compare.with_analysis(d, ("tran", 10e-12, 1e-9))


def crowd():
    """400 inverters asleep on one supply of 20 ohm and 0.2 pF, which 20 more shake: every sleeper's error lands in one node."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, .2e-9, 50e-12, 50e-12, .4e-9, 1e-9)
    d.vdc("vlow", "low", "0", .1)
    d.r("vdd", "rail", 20.0)
    d.c("rail", "0", .2e-12)
    for k in range(400):
        d.inverter("low", f"q{k}", vdd="rail")
    inverters(d, 20, vdd="rail", load=2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 3e-9))


# Built to break a replay whose region of trust comes from what the device showed so far.
def opamp(closed):
    """The `iterations` batch's amplifier (its own.py): five transistors and a common-source stage, a follower or open."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vdc("vbias", "bias", "0", 0.55)
    minus = "out"
    if closed:
        d.vpulse("vin", "plus", "0", 0.55, 0.75, 0.2e-9, 20e-12, 20e-12, 1.8e-9, 4e-9)
    else:
        d.vpulse("vin", "plus", "0", 0.57, 0.63, 2e-9, 0.2e-9, 0.2e-9, 18e-9, 40e-9)
        d.vdc("vref", "minus", "0", 0.6)
        minus = "minus"
    d.m("nch", 3.2, "tail", "bias", "0", "0")
    d.m("nch", 3.2, "mirror", minus, "tail", "0")
    d.m("nch", 3.2, "first", "plus", "tail", "0")
    d.m("pch", 1.6, "mirror", "mirror", "vdd", "vdd")
    d.m("pch", 1.6, "first", "mirror", "vdd", "vdd")
    d.m("pch", 6.4, "out", "first", "vdd", "vdd")
    d.m("nch", 6.4 if closed else 4, "out", "bias", "0", "0")
    if closed:
        d.c("out", "zero", 10e-15)
        d.r("zero", "first", 1e3)
    d.c("out", "0", 5e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9) if closed else ("tran", 0.1e-9, 40e-9))


def analog_chain():
    """The `iterations` batch's eight inverters at their threshold: a gain of 23 a stage."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.56, 0.572, 1e-9, 0.2e-9, 0.2e-9, 19e-9, 40e-9)
    inverters(d, 8)
    return compare.with_analysis(d, ("tran", 0.1e-9, 40e-9))


GAIN = {"opamp_loop": lambda: opamp(True), "opamp_open": lambda: opamp(False), "chain_analog": analog_chain}
ATTACKS = {"sleeper": sleeper, "latch": latch, "crossing": crossing, "snap": snap, "crowd": crowd}
RECORD = os.path.join(HERE, "cases.json")
shared = cases.describe
cases.describe = lambda name: (ATTACKS | GAIN)[name]() if name in ATTACKS | GAIN else shared(name)

GROUPS = {"attack": (list(ATTACKS), list(ATTACKS)),
          "big": (["tran_chain_10k", "logic_10k"], ["tran_chain_10k", "logic_10k", "sram_10k", "ring_10k", "tran_post_2k"]),
          "gain": (["opamp_loop", "opamp_open", "chain_analog"], ["opamp_loop", "opamp_open", "chain_analog"])}

if __name__ == "__main__":
    if sys.argv[1:2] == ["make"]:
        import json
        cases.RECORD = RECORD
        record = json.load(open(RECORD)) if os.path.exists(RECORD) else {}
        names = sys.argv[2:] or list(ATTACKS)
        if names == ["all"]:
            names = list(ATTACKS) + GROUPS["big"][1] + GROUPS["gain"][1]
        for name in names:
            if not os.path.exists(os.path.join(cases.DATA, "cases", name + ".fine")):
                cases.make(name, False, record)
        sys.exit()
    cases.GROUPS.update(GROUPS)
    cases.TRANSIENT = cases.TRANSIENT + tuple(GROUPS)
    if sys.argv[1:2] == ["bound"]:
        import bound
        del sys.argv[1]
        sys.exit(bound.main())
    import run
    sys.exit(run.main())
