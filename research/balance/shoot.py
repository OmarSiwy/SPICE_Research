#!/usr/bin/env python3
"""What `.pss` costs beside `.hb` and beside the transient of `.four`: python3 -I shoot.py <circuit-spice built with counts.patch> [part of a name]"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import count  # noqa: E402
import decks  # noqa: E402

wanted = {"BSIM4 switch on 20f, 8", "BSIM4 switch on 1p, 8", "clocked pair, 8", "ring mixer, 8", "switched capacitor, 8", "rectifier, slow output, 8", "Gilbert cell, 8", "corpus ring_oscillator, 15",
          "amplifier 10, 0.1 V", "amplifier 1000, 0.1 V", "amplifier 1000, 0.5 V", "Gilbert cells, 50", "inverters, 6, at 1 GHz", "inverters, 40, at 1 GHz", "buck", "amplifier of 20, 40 wires each"}
print(f"{'deck':32}{'n':>6}{'periods':>8}{'evals':>7}{'.pss':>9}{'.hb':>9}{'5 T .tran':>10}   millions of instructions, without the reading and the operating point")
for name, kind, deck, tone, harmonics in decks.every():
    if name not in wanted or len(sys.argv) > 2 and sys.argv[2] not in name:
        continue
    empty = count.counted(sys.argv[1], deck, ".op")[0]
    try:
        pss, told = count.counted(sys.argv[1], deck, f".pss {tone} 256")
        balance = count.counted(sys.argv[1], deck, f".hb {tone} {harmonics}")[0]
        period = 1 / float(tone.split()[-1].replace("meg", "e6").replace("g", "e9").replace("k", "e3"))
        four = count.counted(sys.argv[1], deck, f".tran {period / 200:g} {5 * period:g} 0 {period / 200:g}")[0]
    except subprocess.TimeoutExpired:
        print(f"{name:32} over 900 s")
        continue
    found = re.findall(r"SHOOT n=(\d+) steps=256 period=\d+ newton=(\d+)", told)
    said = "NOT COMPLETE" if "NOT COMPLETE" in told else ""
    print(f"{name:32}{found[0][0] if found else '-':>6}{len(found):8}{sum(int(one[1]) for one in found):7}{(pss - empty) / 1e6:9.1f}{(balance - empty) / 1e6:9.1f}{(four - empty) / 1e6:10.1f}  {said}", flush=True)
