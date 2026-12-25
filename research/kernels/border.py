#!/usr/bin/env python3
"""Decks for the border between a transistor closed over its inner nodes and one left open (docs/DECISIONS.md DN4): rows of bipolar
switches and of inverters of SkyWater's transistors as drawn. `bipolar_8_by_2` is eight switches in batches of two: a geometry is a batch of
its own, so every second one is a little larger. An inverter is an n and a p: `drawn_8_by_1` is four inverters and eight batches.
Usage: border.py <drawn deck with SkyWater's two cards> <folder>"""
import sys

BIPOLAR = "bf=100.0 cjc=5e-14 cje=1e-13 is=1e-16 rb=50.0 rc=5.0 re=1.0 tf=1e-11 type=1.0 vaf=60.0"


def bipolar(count, by):
    cards = [f"card c{k} gummel_poon {by} geometry area={1 + 0.01 * k} parameters {BIPOLAR}" for k in range(count // by)]
    lines, drive = ["vdc vcc 0 3.0", "vpulse in 0 0.0 3.0 1e-9 5e-11 5e-11 4e-9 1e-8"], "in"
    for k in range(count):
        lines += [f"r {drive} b{k} 5000.0", f"r vcc c{k} 1000.0", f"c c{k} 0 5e-14", f"x c{k // by} 1.0 c{k} b{k} 0 0"]
        drive = f"c{k}"
    return ["vcc", "in"] + [f"{kind}{k}" for k in range(count) for kind in "bc"], cards, lines, "tran 5e-11 1e-7", drive


def drawn(count, by, source):
    pulls = [line.split(" geometry ")[1] for line in open(source) if line.startswith("card c") and " bsim4va " in line][:2]

    def card(name, text, group):
        geometry, _, parameters = text.strip().partition(" parameters ")
        fields = dict(field.split("=") for field in geometry.split())
        fields["w"] = repr(float(fields["w"]) * (1 + 0.0001 * group))
        return f"card {name} bsim4va {by} geometry " + " ".join(f"{key}={value}" for key, value in fields.items()) + " parameters " + parameters

    stages = count // 2
    cards = [card(f"c{2 * group + side}", text, group) for group in range(stages // by) for side, text in enumerate(pulls)]
    lines, drive = ["vdc vdd 0 1.8", "vpulse in 0 0.0 1.8 1e-10 5e-11 5e-11 4.5e-10 1e-9"], "in"
    for k in range(stages):
        first = 2 * (k // by)
        lines += [f"c o{k} 0 2e-15", f"x c{first} 1.0 o{k} {drive} vdd vdd", f"x c{first + 1} 1.0 o{k} {drive} 0 0"]
        drive = f"o{k}"
    return ["vdd", "in"] + [f"o{k}" for k in range(stages)], cards, lines, f"tran 1e-11 {'1e-9' if stages > 100 else '1e-8'}", drive


def main():
    source, folder = sys.argv[1:]
    decks = {f"bipolar_{count}_by_{by}": bipolar(count, by) for count, by in ((1, 1), (2, 2), (8, 1), (8, 2), (9, 3), (8, 4), (8, 8))}
    decks |= {f"drawn_{count}_by_{by}": drawn(count, by, source) for count, by in ((2, 1), (4, 2), (8, 1), (8, 2), (12, 3), (8, 4), (640, 1), (640, 320))}
    for name, (nodes, cards, lines, analysis, watched) in decks.items():
        open(f"{folder}/{name}.tran.txt", "w").write("\n".join([f"node {node}" for node in nodes] + cards + lines + [analysis, f"watch {watched}"]) + "\n")


main()
