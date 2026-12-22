#!/usr/bin/env python3
"""Prices every counted row of a held, thinned matrix (couple.py's tables) with price_layout.py: price_rows.py <table> ..."""
import os, re, subprocess, sys
here = os.path.dirname(os.path.abspath(__file__)); data = "/home/claude/work/testbed-data-card/cases/"
LEVELS = {"digital_pll": 39, "caravel_clocking": 45}; ALLOWED = {"digital_pll": 65, "caravel_clocking": 58}      # levels: setup_levels.py, minimum degree
rows = {}
for path in sys.argv[1:]:
    for line in open(path):
        m = re.match(r"(digital_pll|caravel_clocking)\s+(\d+) pencil(@\S*thin=\S+):1e-3!!\s+(.*)", line)
        if not m or "@single=1" not in m[3]: continue
        n = m[4].split(); made = re.search(r"shifts made (\d+)(?: in (\d+) batches)?, entries held (\d+)", line)
        if not made: continue
        stretch = re.search(r"segment=(\d+)", m[3]); form = "chain" if not stretch else "alone" if stretch[1] == "1" else "s" + stretch[1]
        rows[m[1], int(m[2]), m[3]] = (n[2], n[3], n[4], form, made[3], made[1], made[2] or "10")
out = []
for (case, w, name), (rounds, evals, applied, form, entries, shifts, batches) in rows.items():
    p = subprocess.run([sys.executable, here + "/price_layout.py", data + case + ".txt", str(w), rounds, evals, applied, form, entries, shifts, batches, str(LEVELS[case]), "f32"], capture_output=True, text=True, check=True).stdout
    ms = [float(x) for x in re.findall(r"ALL\s+([\d.]+)", p)]; out.append((case, ms[1], ms[0], ms[2], ms[3], w, name.replace("@single=1", "").replace("@near=0.05", ""), rounds, applied, entries, batches))
print("ms: H100 as laid out, scattered x4; A100 the same two. ~ : batches assumed 10")
for r in sorted(out): print(f"{r[0]:17} {r[2]:6.1f} {r[1]:6.1f}  {r[3]:6.1f} {r[4]:6.1f}  W {r[5]:2} {r[6]:36} {r[7]:>3} rounds {r[8]:>5} applications {r[9]:>7} entries {r[10]:>2} batches  {'under' if r[1] < ALLOWED[r[0]] else 'straddles' if r[2] < ALLOWED[r[0]] else 'over'} {ALLOWED[r[0]]}")
