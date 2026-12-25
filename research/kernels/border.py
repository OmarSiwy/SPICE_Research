#!/usr/bin/env python3
"""Decks for the border between a transistor closed over its inner nodes and one left open (docs/DECISIONS.md DN4): rows of 1, 2 and 8
bipolar switches of one card, of 8 with an area each of its own, and inverters of SkyWater's transistors as drawn, 1, 4 and 320 of them, alike
(`same`) or each with a width of its own (`own`), which is a batch of its own.
Usage: border.py <drawn deck with SkyWater's two cards> <folder>"""
import sys

BIPOLAR = "bf=100.0 cjc=5e-14 cje=1e-13 is=1e-16 rb=50.0 rc=5.0 re=1.0 tf=1e-11 type=1.0 vaf=60.0"


def bipolar(stages, own):
    cards = [f"card c{k} gummel_poon 1 geometry area={1 + 0.01 * k} parameters {BIPOLAR}" for k in range(stages)] if own else [f"card c0 gummel_poon {stages} geometry area=1.0 parameters {BIPOLAR}"]
    lines = ["vdc vcc 0 3.0", "vpulse in 0 0.0 3.0 1e-9 5e-11 5e-11 4e-9 1e-8"]
    drive = "in"
    for k in range(stages):
        lines += [f"r {drive} b{k} 5000.0", f"r vcc c{k} 1000.0", f"c c{k} 0 5e-14", f"x c{k if own else 0} 1.0 c{k} b{k} 0 0"]
        drive = f"c{k}"
    return ["vcc", "in"] + [f"{kind}{k}" for k in range(stages) for kind in "bc"], cards, lines, "tran 5e-11 1e-7", drive


def drawn(stages, own, source):
    pull_up, pull_down = [line.split(" geometry ")[1] for line in open(source) if line.startswith("card c") and " bsim4va " in line][:2]
    def card(name, text, count, k):
        geometry, _, parameters = text.strip().partition(" parameters ")
        fields = dict(field.split("=") for field in geometry.split())
        fields["w"] = repr(float(fields["w"]) * (1 + 0.0001 * k))
        return f"card {name} bsim4va {count} geometry " + " ".join(f"{key}={value}" for key, value in fields.items()) + " parameters " + parameters
    cards = [card(f"c{2 * k + side}", text, 1, k) for k in range(stages) for side, text in enumerate((pull_up, pull_down))] if own else [card("c0", pull_up, stages, 0), card("c1", pull_down, stages, 0)]
    lines, drive = ["vdc vdd 0 1.8", "vpulse in 0 0.0 1.8 1e-10 5e-11 5e-11 4.5e-10 1e-9"], "in"
    for k in range(stages):
        first = 2 * k if own else 0
        lines += [f"c o{k} 0 2e-15", f"x c{first} 1.0 o{k} {drive} vdd vdd", f"x c{first + 1} 1.0 o{k} {drive} 0 0"]
        drive = f"o{k}"
    return ["vdd", "in"] + [f"o{k}" for k in range(stages)], cards, lines, f"tran 1e-11 {'1e-9' if stages > 100 else '1e-8'}", drive


def main():
    source, folder = sys.argv[1:]
    decks = {f"bipolar_{n}_{'own' if own else 'same'}": bipolar(n, own) for n, own in ((1, 0), (2, 0), (8, 0), (8, 1))}
    decks |= {f"drawn_{2 * n}_{'own' if own else 'same'}": drawn(n, own, source) for n, own in ((1, 0), (4, 0), (4, 1), (320, 0), (320, 1))}
    for name, (nodes, cards, lines, analysis, watched) in decks.items():
        open(f"{folder}/{name}.tran.txt", "w").write("\n".join([f"node {node}" for node in nodes] + cards + lines + [analysis, f"watch {watched}"]) + "\n")


main()
