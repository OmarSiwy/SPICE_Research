#!/usr/bin/env python3
"""Counts for two assembly ideas on the decks of research/vs-ngspice, with ideal sources eliminated.

ES-C7b: which of a transistor's 14 staged slopes end in matrix slots that no other term reaches, so that the kernel could
store them there and skip the staging. Its line: worth it over half.
ES-colour (and r5s-D8): how many groups of transistors that share no node are needed, greedily, so that threads may add
into the matrix with no staging. Its line: dead over 16 colours."""
import collections, os, sys
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../vs-ngspice"))
import compare

G = [("d", "d"), ("d", "g"), ("d", "b"), ("b", "d"), ("b", "b")]
C = [(r, c) for r in "dgb" for c in "dgb"]
CASES = sys.argv[1:] or ["tran_chain_100", "tran_chain_1k", "tran_chain_10k", "tran_post_200", "tran_post_2k", "ring_100", "ring_1k", "logic_100",
                         "logic_1k", "logic_10k", "sram_100", "sram_1k", "sram_10k", "sampler_1k", "op_mesh_1k"]
print(f"{'case':16s} transistors  terms/slot  slots with one term  cells stored straight  cells that end nowhere  colours")
for name in CASES:
    deck = compare.CASES[name]()
    fixed = {"0"} | {n for s in deck.sources for n in s[1:3]}
    slots, places = collections.Counter(), []
    users, colour = collections.defaultdict(set), []
    for _, d, g, s, b in deck.transistors:
        at = {"d": d, "g": g, "s": s, "b": b}
        for plane, entries in (("g", G), ("c", C)):
            for r, c in entries:                             # the source's row and column are minus the others' sums
                here = collections.Counter()
                for row, a in ((at[r], 1), (at["s"], -1)):
                    for column, e in ((at[c], 1), (at["s"], -1)):
                        if row not in fixed and column not in fixed: here[plane, row, column] += a * e
                here = [k for k, v in here.items() if v]
                places.append(here)
                slots.update(here)
        free = {d, g, s, b} - fixed
        taken = set().union(*(users[n] for n in free)) if free else set()
        mine = next(k for k in range(len(taken) + 1) if k not in taken)
        colour.append(mine)
        for n in free: users[n].add(mine)
    alone = sum(1 for p in places if p and all(slots[k] == 1 for k in p))
    print(f"{name:16s} {len(deck.transistors):11d} {sum(slots.values()) / len(slots):11.2f} {sum(v == 1 for v in slots.values()) / len(slots):20.0%} "
          f"{alone / len(places):22.0%} {sum(not p for p in places) / len(places):23.0%} {max(colour) + 1:8d}")
