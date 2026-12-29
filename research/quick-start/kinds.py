#!/usr/bin/env python3
"""The campaign's circuits on other transistors: kinds.py finfet|psp103|tunnel <asap7 chain of research/finfet/chain.py> <into> <deck.txt>...
Takes the decks whose only cards are BSIM4's. `finfet`: ASAP7's card of the same polarity, a fin for each 200 nm of an n channel's width and each 400 of a
p channel's, every source scaled so that the largest is 0.7 V. `psp103`: PSP103's own defaults at the same length and width, the volts as they are.
`tunnel`: the same BSIM4 card with its gate's tunnelling switched on. Kinds of activity, not designs."""
import os
import re
import sys

# The gate's tunnelling, 1e-7 A at 1.2 V for the n channel of 800 nm and 5e-11 for the p. `pigcd` as every published card gives it: worked out by the model it makes amperes, in ngspice too.
TUNNEL = {"n": " igcmod=1.0 igbmod=1.0 pigcd=1.0 aigc=0.012 bigc=0.0028 cigc=0.002 aigsd=0.012 bigsd=0.0028 cigsd=0.002", "p": " igcmod=1.0 igbmod=1.0 pigcd=1.0"}
what, chain, into, *decks = sys.argv[1:]
given = open(chain).read()
words = {sign: re.search(rf"^card \S+ bsimcmg \d+ geometry  parameters (type={sign}1\.0 .*)$", given, re.M)[1] for sign in ("", "-")}
made = 0
for deck in decks:
    text = open(deck).read()
    if "bsim4va" not in text or re.search(r"^card \S+ (?!bsim4va)\S+", text, re.M):
        continue
    volts = [abs(float(w)) for w in re.findall(r"^vdc \S+ \S+ (\S+)", text, re.M)] + [abs(float(w)) for w in re.findall(r"^vpulse \S+ \S+ \S+ (\S+)", text, re.M)]
    scale = 0.7 / max(volts, default=0.7) if what == "finfet" else 1
    out = []
    for line in text.splitlines():
        w = line.split()
        if not w:
            continue
        if w[0] == "card":
            sign = "-" if re.search(r"\btype=-1", line) else ""
            width, length = re.search(r" w=(\S+)", line), re.search(r" l=(\S+)", line)
            if what == "finfet":
                fins = max(1, round(float(width[1]) / (4e-7 if sign else 2e-7))) if width else 3
                line = f"card {w[1]} bsimcmg {w[3]} geometry  parameters " + re.sub(r"\bnfin=\S+", f"nfin={float(fins)}", words[sign])
            elif what == "psp103":
                line = f"card {w[1]} psp103 {w[3]} geometry l={length[1] if length else 1e-7} w={width[1] if width else 1e-6} parameters type={sign}1.0"
            else:
                line += TUNNEL["p" if sign else "n"]
        elif w[0] == "x" and what == "finfet":
            line += " 0"  # the fifth terminal, the temperature's
        elif w[0] in ("vdc", "nodeset") and what == "finfet":
            line = " ".join([*w[:-1], repr(float(w[-1]) * scale)])
        elif w[0] in ("vpulse", "vsine") and what == "finfet":
            line = " ".join([*w[:3], *(repr(float(v) * scale) for v in w[3:5]), *w[5:]])
        out.append(line)
    open(os.path.join(into, f"{what}_{os.path.basename(deck)}"), "w").write("\n".join(out) + "\n")
    made += 1
print(made, "of", len(decks))
