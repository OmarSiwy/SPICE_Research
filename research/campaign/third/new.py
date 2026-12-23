#!/usr/bin/env python3
"""Eight circuits that nobody has run, for the line of REPORT.md.

    TESTBED_DATA=<folder> python3 new.py make [name ...]       decks, ngspice's answers, fine references
"""
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, "..", "evaluations"), os.path.join(HERE, "..", "..", "testbed")]
import own  # noqa: E402  (its circuits, and cases.py and compare.py on the path)
import cases  # noqa: E402
import compare  # noqa: E402

tran = compare.with_analysis
NEW = {
    "w_ring_0v9": lambda: own.at_supply(0.9, lambda: own.other_rings(7, 21, 5e-9)),
    "w_ring_wires": lambda: cases.wires(own.other_rings(9, 23, 4e-9), 5),
    "w_logic_2k": lambda: tran(compare.logic(11, 55, seed=77), ("tran", 10e-12, 1.5e-9)),
    "w_logic_wires_1v0": lambda: own.at_supply(1.0, lambda: cases.wires(tran(compare.logic(9, 30, seed=78), ("tran", 10e-12, 2e-9)), 4)),
    "w_sram_1v1": lambda: own.at_supply(1.1, lambda: tran(compare.sram(17, 13), ("tran", 10e-12, 1e-9))),
    "w_mixed_chain": lambda: own.mixed_chain(330, 79),
    "w_feedback_chain": lambda: own.feedback_chain(24),
    "w_wired_mesh": lambda: cases.pulsed_mesh(13, 10),
}
shared = cases.describe
cases.describe = lambda name: NEW[name]() if name in NEW else shared(name)

if __name__ == "__main__":
    cases.RECORD = os.path.join(cases.DATA, "third.json")
    for name in sys.argv[2:] or NEW:
        if not os.path.exists(os.path.join(cases.DATA, "cases", name + ".fine")):
            cases.make(name, False, {})
