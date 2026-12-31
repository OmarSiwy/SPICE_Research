#!/usr/bin/env python3
"""`logic_10k` with a diode at every hundredth transistor's output, blocking or conducting: what the host's part beside a card costs (section 13 of README.md).

    python3 -I diodes.py <logic_10k.txt> <folder>      writes logic_10k.txt, logic_10k_blocking.txt and logic_10k_clamped.txt there"""
import os, sys

source, folder = sys.argv[1:]
text = open(source).read()
lines = text.splitlines()
card = max(i for i, line in enumerate(lines) if line.startswith("card "))
last = max(i for i, line in enumerate(lines) if line.startswith("m "))
drains = [d for d in dict.fromkeys(line.split()[2] for line in lines if line.startswith("m nch ")) if d not in ("0", "vdd")]
picked = drains[::max(1, len(drains) // 104)][:104]
os.makedirs(folder, exist_ok=True)
open(os.path.join(folder, "logic_10k.txt"), "w").write(text)
for name, ends in (("blocking", "0 {}"), ("clamped", "{} 0")):
    made = lines[:card + 1] + [f"card dio diode {len(picked)} geometry area=1.0 parameters is=1e-15 cjo=1e-15 n=1.0"] + lines[card + 1:last + 1]
    made += ["x dio 1.0 " + ends.format(d) for d in picked] + lines[last + 1:]
    open(os.path.join(folder, f"logic_10k_{name}.txt"), "w").write("\n".join(made) + "\n")
