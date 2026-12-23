#!/usr/bin/env python3
"""Writes logic_1k and ring_1k with BSIM3 and BSIM3SOI-FD transistors, 0.18 um and 1.8 V, to /home/claude/work/decks/<case>_<model>.txt, for ab.py.
Usage (inside `spice-env`, after decks.py): python3 research/audit/other_models.py. The driver needs -Dmodels=bsim4va,diode,mos1,psp103,bsim3,b3soifd.
Every node is loaded with 3 fF for BSIM3: models/bsim3.va holds no charge."""
D = "/home/claude/work/decks/"
CARDS = {"bsim3": ("tox=4e-9 toxm=4e-9 k1=0.5 k2=-0.02 nch=3e17", "0.45"), "b3soifd": ("tox=4e-9 tsi=5e-8 tbox=1e-7", "0.4")}
for case in ("logic_1k", "ring_1k"):
    for model, (common, vth) in CARDS.items():
        lines, free = [], []
        for line in open(f"{D}{case}.txt"):
            word = line.split()
            if word[0] == "card":
                p = word[1][0] == "p"
                size = ["l=1.8e-07" if w[:2] == "l=" else w for w in word[5:word.index("parameters")] if model == "bsim3" or w[:2] in ("w=", "l=")]
                line = " ".join(["card", word[1], model, word[3], "geometry", *size, "parameters", "type=" + ("-1" if p else "1"), common, "vth0=" + ("-" if p else "") + vth,
                                 "vsat=9e4", "u0=120 rdsw=300" if p else "u0=400 rdsw=150"]) + "\n"
            elif word[0] in ("vdc", "vpulse"):
                line = line.replace(" 1.2", " 1.8", 1)
                free.remove(word[1])
            elif word[0] == "node":
                free.append(word[1])
            elif word[0] == "tran" and model == "bsim3":
                lines += [f"c {node} 0 3e-15\n" for node in free]
            lines.append(line)
        open(f"{D}{case}_{model}.txt", "w").writelines(lines)
