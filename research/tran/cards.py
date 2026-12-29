#!/usr/bin/env python3
"""Cards of FinFETs beyond ASAP7's regular threshold, one file a set, each as `finfets.py` reads its first argument:
    cards.py <ASAP7's 7nm_TT_160803.pm> <ngspice's examples/osdi/bsimcmg/Modelcards> <into>
The kit's other thresholds (lvt, slvt, sram), its regular one at -40, 25 and 125 degrees and at 60 nm, and ngspice's example card,
which no shape of `build/shapes.zig` takes: it was judged behind two shapes made for the trial."""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
SCALE = {"f": 1e-15, "p": 1e-12, "n": 1e-9, "u": 1e-6, "m": 1e-3, "k": 1e3, "g": 1e9, "": 1}
declared = set(re.findall(r"(?:parameter\s+(?:real|integer)\s+|`(?:mpr|bpr|ipr|mpi|bpi|ipi)\w+\(\s*)(\w+)", open(os.path.join(ROOT, "models", "bsimcmg.va")).read().lower()))


def cards_of(path):
    cards = {}
    for line in open(path):
        line = line.split("$")[0].strip()
        if line.lower().startswith(".model"):
            _, name, _, line = (line + " ").split(" ", 3)
            card = cards[name.lower()] = {}
        elif not line.startswith("+"):
            continue
        for k, v, unit in re.findall(r"(\w+)\s*=\s*([-+]?[\d.]+(?:[eE][-+]?\d+)?)([a-zA-Z]*)", line):
            if k.lower() in declared - {"level", "version", "type"}:
                card[k.lower()] = float(v) * SCALE[unit.lower()[:1]]
    return cards


kit = cards_of(sys.argv[1])
rvt = [kit["nmos_rvt"], kit["pmos_rvt"]]
sets = {vt: [kit[f"nmos_{vt}"] | {"l": 20e-9}, kit[f"pmos_{vt}"] | {"l": 20e-9}] for vt in ("lvt", "slvt", "sram")}
sets |= {name: [c | {"l": 20e-9, "$temperature": kelvin} for c in rvt] for name, kelvin in (("cold", 233.15), ("nominal", 298.15), ("hot", 398.15))}
sets["long"] = [c | {"l": 60e-9} for c in rvt]
sets["example"] = [next(iter(cards_of(os.path.join(sys.argv[2], f"modelcard.{kind}")).values())) for kind in ("nmos", "pmos")]
os.makedirs(sys.argv[3], exist_ok=True)
for name, pair in sets.items():
    with open(os.path.join(sys.argv[3], name + ".txt"), "w") as out:
        for i, (sign, card) in enumerate(zip(("1.0", "-1.0"), pair)):
            print(f"card c{i} bsimcmg 500 geometry  parameters type={sign}", *(f"{k}={float(v)!r}" for k, v in (card | {"nfin": 3.0}).items()), file=out)
