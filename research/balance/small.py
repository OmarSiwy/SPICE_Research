#!/usr/bin/env python3
"""The small signals and the noise about a period, by counts: python3 -I small.py <circuit-spice built with counts.patch> [part of a name]
A line a deck and card: the orbits that were solved, the solves of the conversion matrix with their Krylov steps (all, and the most), the instructions in millions
of the card and those of an `.hb` alone, and what a frequency costs."""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import count  # noqa: E402
import decks  # noqa: E402
import judges  # noqa: E402

AC = decks.sized(1000)
NOISY = "ck lo 0 "
CASES = [
    ("Gilbert cell", judges.cell(), "100meg", 32, "vrf", "op,on"),
    ("Gilbert cells, 50", decks.cells(50).replace("vrf s 0 0.7", "vrf s 0 0.7 ac 1"), "100meg", 32, "vrf", "x1.op,x1.on"),
    ("clocked pair", decks.kept.B4 + judges.PAIR, "100meg", 32, "vs", "a,b"),
    ("ring mixer", judges.RING, "100meg", 32, "vs", "a,b"),
    ("amplifier 1000", AC, "100meg", 32, "vin", "out"),
    ("switched capacitor", judges.PUMPED[2][1] + judges.CLOCK, "1meg", 32, "vs", "y"),
    ("BSIM4 switch on 1p", decks.kept.switch("1p").replace("vdd in 0 0.4", "vdd in 0 0.4 ac 1"), "10meg", 64, "vdd", "x"),
]

print(f"{'deck':22}{'card':9}{'points':>7}{'orbits':>7}{'solves':>7}{'krylov':>7}{'most':>5}{'Minstr':>9}{'.hb':>8}{'M a point':>10}  said")
for name, deck, tone, harmonics, source, output in CASES:
    if len(sys.argv) > 2 and sys.argv[2] not in name:
        continue
    empty = count.counted(sys.argv[1], deck, ".op")[0]
    alone = count.counted(sys.argv[1], deck, f".hb {tone} {harmonics}")[0] - empty
    top = float(tone.replace("meg", "e6"))
    for card in ("hbac", "hbnoise", "pac", "pnoise"):
        sweep = f"dec 10 {top / 1000:g} {top * 10:g}"
        text = {"hbac": f".hb {tone} {harmonics}\n.hbac {sweep}", "hbnoise": f".hb {tone} {harmonics}\n.hbnoise v({output}) {source} {sweep}",
                "pac": f".pac {tone} {sweep}", "pnoise": f".pnoise v({output}) {source} {sweep} {tone}"}[card]
        instructions, told = count.counted(sys.argv[1], deck, text)
        steps = [int(found) for found in re.findall(r"CONV .* krylov=(\d+)", told)]
        orbits = len(re.findall(r"HB n=\d+ S=\d+ round=1 ", told))
        said = " ".join(re.findall(r"refused.*|NOT COMPLETE.*|not kept: .*?%", told))[:90]
        print(f"{name:22}{card:9}{41:7}{orbits:7}{len(steps):7}{sum(steps):7}{max(steps, default=0):5}{(instructions - empty) / 1e6:9.1f}{alone / 1e6:8.1f}{(instructions - empty - alone) / 41e6:10.2f}  {said}", flush=True)
