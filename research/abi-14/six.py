#!/usr/bin/env python3
"""The six models that no netlist reaches (docs/DECISIONS.md M2), each in a stage with a load through the timing driver: the answers of two builds beside each other.

    python3 -I research/abi-14/six.py <vs-driver of VerA's models> <the other's> <into> [<part of a name>...]

Both are built with `-Dmodels=bsimbulk,bsimimg,bsimsoi_va,hisimhv_va,hisimsoi,hisimsotb,...`. A line a deck: the status, whether the steps and iterations are the same, and the furthest apart two values of a row are, in
tenths of Newton's tolerance. The decks stay in <into>, in the text of `research/vs-ngspice/deck.zig`.
"""
import os
import re
import subprocess
import sys

STAGE = """node s
node d
node g
{nodes}card c {model} 1 geometry {geometry} parameters {card}
vdc s 0 {supply}
{input}r s d {load}
c d 0 5e-15
{extra}x c 1.0 {terminals}
{analysis}
watch d g
"""
MODELS = {
    "bsimbulk": dict(supply=1.2, load=2000, geometry="w=2e-06 l=1e-07", terminals="d g 0 0 0", nodes="", extra=""),
    "bsimimg": dict(supply=0.9, load=2000, geometry="w=1e-06 l=3e-08", terminals="d g 0 0 0", nodes="", extra=""),
    "bsimsoi_va": dict(supply=1.2, load=2000, geometry="w=2e-06 l=1e-07", terminals="d g 0 0 b 0", nodes="node b\n", extra="r b 0 1e6\n"),
    "hisimhv_va": dict(supply=5, load=2000, geometry="w=5e-06 l=2e-06", terminals="d g 0 0 0 t", nodes="node t\n", extra="r t 0 1.0\n"),
    "hisimsoi": dict(supply=1.2, load=2000, geometry="w=2e-06 l=1e-07", terminals="d g 0 0 b t", nodes="node b\nnode t\n", extra="r b 0 1e6\nr t 0 1.0\n"),
    "hisimsotb": dict(supply=1.2, load=2000, geometry="w=2e-06 l=1e-07", terminals="d g 0 0", nodes="", extra=""),
}


# The plain card, then one with nodes inside. HiSIM's demand flags for the nodes they are connected by.
CARDS = {"hisimhv_va": ("cosubnode=1", "cosubnode=1 corg=1 coselfheat=1"), "hisimsoi": ("cobcnode=1", "cobcnode=1 corg=1"), "hisimsotb": ("", "corg=1")}


def run(program, deck, out, *options):
    if os.path.exists(out):
        os.remove(out)
    done = subprocess.run([program, deck, out, "workers=1", "repeats=1", *options], capture_output=True, text=True)
    text = open(out).read() if os.path.exists(out) else ""
    found = {key: (re.search(rf"^{key} (.*)$", text, re.M) or [0, ""])[1] for key in ("status", "steps")}
    rows = [[float(word) for word in line.split()[1:]] for line in text.split("\n") if re.match(r"(row|point) ", line)]
    return found, rows, done.stderr.strip().split("\n")[-1][:150]


first, second, into, *parts = sys.argv[1:]
os.makedirs(into, exist_ok=True)
bad = 0
for model, given in MODELS.items():
    volts = given["supply"]
    dc, pulse = f"vdc g 0 {0.7 * volts}\n", f"vpulse g 0 0.0 {volts} 2e-10 5e-11 5e-11 1e-09 2.5e-09\n"
    for name, source, analysis, options in (("op", dc, "op", []), ("dc", dc, f"dc 1 0 {volts} {volts / 40}", []), ("ac", dc, "ac 1 4 1e3 1e11", []), ("noise", dc, "ac 1 3 1 1e10", ["noise=d"]), ("tran", pulse, "tran 1e-11 6e-09", [])):
        for card in CARDS.get(model, ("", "rgatemod=1 rdsmod=1")):
            stem = f"{model}.{name}{'.inner' if card and card != CARDS.get(model, ('',))[0] else ''}"
            if parts and not any(part in stem for part in parts):
                continue
            deck = os.path.join(into, stem + ".txt")
            text = STAGE.format(model=model, card=card, input=source, analysis=analysis, **given)
            # A cold card's temperature stands at ground, which the text says of it (`collapse`); VerA's model of these two shorts the node itself, and may not be shorted twice.
            warm = text.replace("x c 1.0 " + given["terminals"], "r t 0 1.0\nx c 1.0 " + given["terminals"][:-1] + "t").replace("node g\n", "node g\nnode t\n", 1) if model in ("bsimbulk", "bsimsoi_va") else text
            for path, own in ((deck, text), (deck + ".vera", warm)):
                with open(path, "w") as file:
                    file.write(own)
            (a, one, said_a), (b, two, said_b) = run(first, deck + ".vera", os.path.join(into, "out"), *options), run(second, deck, os.path.join(into, "out"), *options)
            if not one or not two:
                print(stem, "VerA:", a["status"] or said_a, "| the other:", b["status"] or said_b)
                bad += bool(one) != bool(two)
                continue
            far, *where = max(((10 * abs(x - y) / (1e-3 * max(abs(x), abs(y)) + 1e-6), x, y) for p, q in zip(one, two) for x, y in zip(p[:3], q[:3])), default=(0, 0, 0))
            same = "same steps" if a == b and len(one) == len(two) else f"VerA {a['steps']} the other {b['steps']}"
            print(stem, a["status"], same, f"{len(one)} rows, {far:.3g} tenths of the tolerance", "the same bytes" if one == two else where if far > 1 else "")
            bad += far > 1 or a != b
sys.exit(bad > 0)
