#!/usr/bin/env python3
"""V22: is the DC pattern a property of the card? Every card of the decks at 4,096 random points and at the two points a start
probes: which of the 16 conductances are ever nonzero. If all instances of a card agree, one instance a card may be probed
instead of all of them, and the model need not say it.    dc_pattern.py <case> ...   TESTBED_DATA as in own.py"""
import ctypes
import os
import sys

import numpy as np

data = os.environ["TESTBED_DATA"]
lib = ctypes.CDLL(os.path.join(data, "model", "libmodel.so"))
lib.card_words.restype = ctypes.c_size_t
at = lambda x: x.ctypes.data_as(ctypes.c_void_p)
rng = np.random.default_rng(1)
for case in sys.argv[1:]:
    lines = [l.split() for l in open(os.path.join(data, "cases", case + ".txt"))]
    devices = sum(l[0] == "m" for l in lines)
    cards = [l for l in lines if l[0] == "card"]
    same, empty = 0, set()
    for l in cards:
        raw = np.zeros(lib.card_words() + 8)
        card = raw[(-raw.ctypes.data // 8) % 8:]
        lib.card_init(at(card))
        values = [w.split("=") for w in l[l.index("parameters") + 1:]] + [w.split("=") for w in l[l.index("geometry") + 1:l.index("parameters")]]
        for name, value in values:
            assert lib.card_set(at(card), name.encode(), ctypes.c_double(float(value))) == 0
        assert lib.card_finish(at(card)) == 0
        def pattern(x):
            out = np.zeros((len(x), 40))
            lib.evaluate(at(card), lib.card_kernel(at(card)), ctypes.c_size_t(len(x)), at(x), at(out))
            return (out[:, 4:20] != 0).any(0)
        everywhere = pattern(rng.uniform(-.3, 1.5, (4096, 4)))
        two = pattern(np.array([[1.2, 1.2, 0, 0], [.6, .3, 0, 0]]) * (1 if "type=1.0" in l else -1))
        same += (everywhere == two).all()
        empty.add("".join("x" if v else "." for v in everywhere))
    print(f"{case}: {len(cards)} cards, {devices} devices; two points on one instance give the pattern of 4,096 random ones for {same}; patterns (rows d g s b) {sorted(empty)}; probing costs {2 * devices} evaluations by instance, {2 * len(cards)} by card")
