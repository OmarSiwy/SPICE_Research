#!/usr/bin/env python3
"""A circuit several times over on one supply: copies.py <deck.txt> <count> <into.txt>. Sources and ground are shared, every other node is each copy's own."""
import sys

deck, count, into = sys.argv[1], int(sys.argv[2]), sys.argv[3]
lines = [l.split() for l in open(deck) if l.split()]
shared = {"0"} | {w[1] for w in lines if w[0] in ("vdc", "vpulse")}
places = {"node": (1,), "m": (2, 3, 4, 5), "c": (1, 2), "r": (1, 2), "nodeset": (1,)}
with open(into, "w") as out:
    for head in ("node", "card", "vdc", "vpulse", "m", "c", "r", "nodeset", "tran", "watch"):
        for w in (l for l in lines if l[0] == head):
            if head not in places or (head == "node" and w[1] in shared):
                if head == "card":
                    w = [*w[:3], str(int(w[3]) * count), *w[4:]]
                print(*w, file=out)
        for k in range(count if head in places else 0):
            for w in (l for l in lines if l[0] == head):
                if head == "node" and w[1] in shared:
                    continue
                print(*(f"{x}@{k}" if k and i in places[head] and x not in shared else x for i, x in enumerate(w)), file=out)
unknown = {l[0] for l in lines} - {"node", "card", "vdc", "vpulse", "m", "c", "r", "nodeset", "tran", "watch"}
assert not unknown, unknown
