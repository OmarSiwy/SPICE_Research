#!/usr/bin/env python3
"""Twelve more circuits that nothing had been chosen on (22 Dec, 22:00): the first twelve were spent on `low=0.2`.

    TESTBED_DATA=<folder> python3 unseen2.py make       decks, ngspice's answers, fine references
"""
import json
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, "..", "evaluations"), os.path.join(HERE, "..", "..", "testbed")]
import own  # noqa: E402  (its circuits, and cases.py and compare.py on the path)
import cases  # noqa: E402
import compare  # noqa: E402

tran = compare.with_analysis
UNSEEN = {
    "v_ring_0v6": lambda: own.at_supply(0.6, lambda: own.other_rings(5, 7, 8e-9)),
    "v_ring_0v8": lambda: own.at_supply(0.8, lambda: own.other_rings(8, 5, 5e-9)),
    "v_ring_long": lambda: own.other_rings(4, 15, 6e-9),
    "v_logic_0v8": lambda: own.at_supply(0.8, lambda: tran(compare.logic(12, 25, seed=31), ("tran", 10e-12, 3e-9))),
    "v_logic_1v2": lambda: own.at_supply(1.2, lambda: tran(compare.logic(15, 30, seed=32), ("tran", 10e-12, 1.5e-9))),
    "v_sram_0v8": lambda: own.at_supply(0.8, lambda: tran(compare.sram(11, 7), ("tran", 10e-12, 1e-9))),
    "v_mixed_chain": lambda: own.mixed_chain(250, 9),
    "v_feedback_chain": lambda: own.feedback_chain(17),
    "v_wired_mesh": lambda: cases.pulsed_mesh(9, 13),
    "v_logic_wires": lambda: cases.wires(tran(compare.logic(10, 18, seed=33), ("tran", 10e-12, 1.5e-9)), 4),
    "v_ring_wires": lambda: cases.wires(own.other_rings(6, 5, 3e-9), 3),
    "v_logic_5k": lambda: tran(compare.logic(14, 100, seed=34), ("tran", 10e-12, 0.8e-9)),
}
shared = cases.describe
cases.describe = lambda name: UNSEEN[name]() if name in UNSEEN else shared(name)

if __name__ == "__main__":
    record = {}
    cases.RECORD = os.path.join(cases.DATA, "unseen2.json")
    for name in UNSEEN:
        if not os.path.exists(os.path.join(cases.DATA, "cases", name + ".fine")):
            cases.make(name, False, record)
