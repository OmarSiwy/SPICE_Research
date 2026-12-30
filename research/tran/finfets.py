#!/usr/bin/env python3
"""The campaign's BSIM4 circuits as FinFETs: finfets.py <asap7 chain.txt of ../finfet/chain.py> <into> <deck.txt>...
Every card becomes ASAP7's of its polarity with one fin for each 200 nm of an n channel's width and each 400 of a p channel's, whose carriers are
here nearly as fast, every volt is scaled from 1.2 to 0.7, half a femtofarad is hung on every
node as in the chains, and the print step is halved to theirs, 5 ps. Not a design anybody drew: kinds of activity, on the model of a FinFET."""
import os
import re
import sys

given = open(sys.argv[1]).read()
words = {sign: re.search(rf"^card \S+ bsimcmg \d+ geometry  parameters (type={sign}1\.0 .*)$", given, re.M)[1] for sign in ("", "-")}
for deck in sys.argv[3:]:
    out, scale = [], 0.7 / 1.2
    for line in open(deck):
        w = line.split()
        if not w:
            continue
        if w[0] == "card":
            sign = "-" if re.search(r"\btype=-1", line) else ""
            fins = max(1, round(float(re.search(r" w=(\S+)", line)[1]) / (4e-7 if sign else 2e-7)))
            line = f"card {w[1]} bsimcmg {w[3]} geometry  parameters " + re.sub(r"\bnfin=\S+", f"nfin={float(fins)}", words[sign])
        elif w[0] == "m":
            line = " ".join(["x", w[1], *(w[6:7] or ["1"]), *w[2:6], "0"])
        elif w[0] == "x":
            line = " ".join([*w[:7], "0"])
        elif w[0] == "vdc":
            line = f"vdc {w[1]} {w[2]} {float(w[3]) * scale!r}"
        elif w[0] == "vpulse":
            line = " ".join([*w[:3], *(repr(float(v) * scale) for v in w[3:5]), *w[5:]])
        elif w[0] in ("nodeset", "start"):
            line = f"{w[0]} {w[1]} {float(w[2]) * scale!r}"
        elif w[0] == "tran":
            line = f"tran {float(w[1]) / 2!r} {w[2]}"
        out.append(line.strip())
    nodes = [l.split()[1] for l in out if l.startswith("node ")]
    held = {l.split()[1] for l in out if l.startswith(("vdc", "vpulse"))}
    at = next(i for i, l in enumerate(out) if l.startswith("tran"))
    out[at:at] = [f"c {n} 0 5e-16" for n in nodes if n not in held]
    name = "fin_" + os.path.basename(deck)
    open(os.path.join(sys.argv[2], name), "w").write("\n".join(out) + "\n")
    print(name, len(nodes), "nodes")
