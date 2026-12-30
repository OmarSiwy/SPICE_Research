#!/usr/bin/env python3
"""KILL.md, 3.4: FinFET logic with flip-flops among it: flops.py <asap7 chain> <into> <seed>...
Random logic of 1,000 and 10,000 transistors, one gate in twelve followed by a flip-flop of two latches behind transmission gates, its clock at rest. `_named`: a nodeset on both nodes of every
latch, as the logic has it: a latch that is open follows its input, the shut one is drawn by dice, and what the deck asks was worked out by walking the gates in order. `_bare`: none."""
import os
import random
import re
import sys

chain, into, *seeds = sys.argv[1:]
cards = {("p" if "type=-1" in l else "n"): re.sub(r"^card \S+ \S+ \d+ ", "", l.strip()) for l in open(chain) if l.startswith("card") and " bsimcmg " in l}
for seed in seeds:
    for size in (1000, 10000):
        d, top = random.Random(f"flops {seed} {size}"), 0.7
        value, lines, sets, count = {"ck": d.random() < 0.5}, [], [], {"n": 0, "p": 0}

        def mos(sign, drain, gate, source, many=1):
            count[sign] += 1
            lines.append(f"x {sign} {float(many)} {drain} {gate} {source} {'0' if sign == 'n' else 'vdd'} 0")

        def inv(a, y):
            mos("n", y, a, "0"), mos("p", y, a, "vdd", 2)
            value[y] = not value[a]

        def latch(data, q, b, on, off):
            """Open where `on` is high."""
            mos("n", q, on, data), mos("p", q, off, data, 2)
            held = value[data] if value[on] else d.random() < 0.5
            value[q] = held
            inv(q, b), inv(b, q + "f")
            mos("n", q, off, q + "f"), mos("p", q, on, q + "f")
            sets.extend(f"nodeset {n} {top if value[n] else 0.0}" for n in (q, b))

        ready = []
        for k in range(8 if size == 1000 else 32):
            value[f"i{k}"] = d.random() < 0.5
            ready.append(f"i{k}")
        sources = [f"vdc {n} 0 {top if value[n] else 0.0}" for n in ("ck", *ready)]
        inv("ck", "cb")
        k = 0
        while sum(count.values()) < size:
            inputs, y = d.sample(ready[-60:], d.choice((1, 2, 2, 3))), f"g{k}"
            nand = d.random() < 0.5
            for sign, rail, series in (("n", "0", nand), ("p", "vdd", not nand)):
                at = y
                for j, one in enumerate(inputs):
                    to = rail if not series or j == len(inputs) - 1 else f"{y}_{sign}{j}"
                    mos(sign, at if series else y, one, to, 2)
                    at = to
            value[y] = not (all if nand else any)(value[i] for i in inputs)
            ready.append(y)
            if k % 12 == 5:
                latch(y, f"q{k}", f"qb{k}", "cb", "ck"), latch(f"qb{k}", f"s{k}", f"t{k}", "ck", "cb")
                ready.append(f"t{k}")
            k += 1
        nodes = dict.fromkeys(["vdd", "ck"] + [w for l in lines for w in l.split()[3:7] if w != "0"] + [l.split()[1] for l in sources])
        text = [*(f"node {n}" for n in nodes), *(f"card {s} bsimcmg {count[s]} {cards[s]}" for s in "np"), f"vdc vdd 0 {top}", *sources, *lines]
        for how, more in (("named", sets), ("bare", [])):
            open(os.path.join(into, f"flops_{size}_{seed}_{how}.txt"), "w").write("\n".join([*text, *more, "op"]) + "\n")
        print(size, seed, sum(count.values()), "transistors", len(sets) // 2, "latches")
