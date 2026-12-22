#!/usr/bin/env python3
"""The testbed's runner with the 10,000-transistor decks beside the shared cases.

    TESTBED_DATA=<own folder> python3 own.py make [unseen | <case> ...]    decks, ngspice's answers, fine references (the big decks)
    TESTBED_DATA=<own folder> python3 own.py bound <args>    testbed/bound.py
    TESTBED_DATA=<own folder> python3 own.py <args>          testbed/run.py, any arguments

TESTBED_DATA holds links to the shared data and its own build folder, so that batches do not build into each other.
The big decks and their references are those the `iterations` batch made (research/campaign/iterations/own.py make).
"""
import os
import random
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import cases  # noqa: E402
import compare  # noqa: E402  (cases.py puts its folder on the path)

RECORD = os.path.join(HERE, "cases.json")


def at_supply(volts, build):
    """A deck of compare.py at another supply voltage."""
    usual, compare.SUPPLY = compare.SUPPLY, volts
    try:
        return build()
    finally:
        compare.SUPPLY = usual


def other_rings(count, seed, end):
    """Rings of 11 to 41 stages in random order, their transistors 1 to 4 times the usual width, started one after another."""
    pick = random.Random(seed)
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    for k in range(4):
        d.vpulse(f"ven{k}", f"en{k}", "0", 0.0, compare.SUPPLY, (30 + 60 * k) * 1e-12, 20e-12, 20e-12, 50e-9, 100e-9)
    for ring in range(count):
        stages, wide = pick.randrange(11, 42, 2), pick.choice((1, 2, 4))
        d.nand2(f"en{ring % 4}", f"r{ring}s{stages - 1}", f"r{ring}s0")
        for stage in range(1, stages):
            d.m("pch", .8 * wide, f"r{ring}s{stage}", f"r{ring}s{stage - 1}", "vdd", "vdd")
            d.m("nch", .4 * wide, f"r{ring}s{stage}", f"r{ring}s{stage - 1}", "0", "0")
    return compare.with_analysis(d, ("tran", 10e-12, end))


def mixed_chain(stages, seed):
    """A chain whose widths, their ratio and their loads are all drawn at random."""
    pick = random.Random(seed)
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", *compare.PULSE)
    previous = "in"
    for k in range(stages):
        d.m("pch", pick.choice((.8, 1.6, 3.2, 6.4)), f"o{k}", previous, "vdd", "vdd")
        d.m("nch", pick.choice((.4, .8, 1.6, 3.2)), f"o{k}", previous, "0", "0")
        if pick.random() < .5:
            d.c(f"o{k}", "0", pick.uniform(.2e-15, 20e-15))
        previous = f"o{k}"
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def feedback_chain(stages):
    """Inverting amplifiers of gain near one, 10 kohm in and 10 kohm back, a step of 100 mV walking down them."""
    d = compare.inverting_chain(stages)
    d.sources = [(n, p, m, ("pulse", (0.5, 0.6, 0.2e-9, 50e-12, 50e-12, 1e-9, 2.5e-9)) if n == "vin" else kind, None) for n, p, m, kind, _ in d.sources]
    return compare.with_analysis(d, ("tran", 10e-12, 3e-9))


# Circuits no idea of this batch had seen when its setting was chosen.
UNSEEN = {
    "u_logic_10k": lambda: compare.with_analysis(compare.logic(20, 150, seed=11), ("tran", 10e-12, 0.4e-9)),
    "u_sram_10k": lambda: compare.with_analysis(compare.sram(40, 41), ("tran", 10e-12, 1e-9)),
    "u_ring_10k": lambda: other_rings(190, 5, 0.8e-9),
    "u_logic_2k": lambda: compare.with_analysis(compare.logic(9, 60, seed=7), ("tran", 10e-12, 1.5e-9)),
    "u_sram_500": lambda: compare.with_analysis(compare.sram(9, 9), ("tran", 10e-12, 1e-9)),
    "u_ring_600": lambda: other_rings(11, 3, 3e-9),
    "u_logic_1v0": lambda: at_supply(1.0, lambda: compare.with_analysis(compare.logic(10, 20, seed=3), ("tran", 10e-12, 2e-9))),
    "u_ring_0v7": lambda: at_supply(0.7, lambda: other_rings(6, 9, 6e-9)),
    "u_mixed_chain": lambda: mixed_chain(400, 2),
    "u_feedback_chain": lambda: feedback_chain(30),
    "u_wired_mesh": lambda: cases.pulsed_mesh(11, 14),
    "u_logic_wires": lambda: cases.wires(compare.with_analysis(compare.logic(8, 25, seed=21), ("tran", 10e-12, 1e-9)), 5),
}
shared = cases.describe
cases.describe = lambda name: UNSEEN[name]() if name in UNSEEN else shared(name)
GROUPS = {"big": (["tran_chain_10k", "logic_10k"], ["tran_chain_10k", "logic_10k", "sram_10k", "ring_10k", "tran_post_2k"]),
          "unseen": (list(UNSEEN)[3:], list(UNSEEN))}

if __name__ == "__main__":
    if sys.argv[1:2] == ["make"]:
        import json
        cases.RECORD = RECORD
        record = json.load(open(RECORD)) if os.path.exists(RECORD) else {}
        for name in (list(UNSEEN) if sys.argv[2:] == ["unseen"] else sys.argv[2:]) or GROUPS["big"][1]:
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
    if "--baseline" in sys.argv:            # the runner reads one record: the shared one and ours
        import json
        both = json.load(open(cases.RECORD)) | json.load(open(RECORD))
        cases.RECORD = os.path.join(cases.DATA, "both.json")
        json.dump(both, open(cases.RECORD, "w"))
    sys.exit(run.main())
