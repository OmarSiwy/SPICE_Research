#!/usr/bin/env python3
"""Runs the stamped driver on each case and prints the parts of the symbolic step in ms (setup.sh parts)."""
import os, subprocess, sys
sys.path.insert(0, ".")
import compare as c

short = lambda d: c.with_analysis(d, ("tran", 10e-12, 0.1e-9))
c.CASES["op_chain_100k"] = lambda: c.chain(50000, False)
c.CASES["tran_chain_100k"] = lambda: short(c.chain(50000, True))
c.CASES["logic_100k"] = lambda: c.with_analysis(c.logic(24, 1250), ("tran", 10e-12, 0.05e-9))
c.CASES["sram_100k"] = lambda: short(c.sram(128, 128)) if hasattr(c, "sram") else None
PARTS = ("layout", "system", "reduce", "factor", "dissect", "match", "order", "postorder", "hold", "lanes",
         "lists", "pattern", "pulls", "jacobian", "rows", "held-entries")
driver, names = sys.argv[1], sys.argv[2:]
for name in names:
    try:
        text = c.CASES[name]().core_text()
    except Exception as why:
        print("PARTS", name, "no deck:", why); continue
    open("/tmp/" + name, "w").write(text)
    try: done = subprocess.run(["taskset", "-c", "0", driver, "/tmp/" + name, "/tmp/answers", "workers=1", "repeats=2"], capture_output=True, text=True, timeout=1200)
    except subprocess.TimeoutExpired: print("PARTS", name, "over 20 minutes"); continue
    if done.returncode:
        print("PARTS", name, "failed", done.stderr[-300:]); continue
    run, symbolic, head, regions = 0, 0, {}, {}
    for line in open("/tmp/answers"):
        f = line.split()
        if f[0] == "row": break
        if f[0] == "run_ns": run = float(f[2]) / 1e6
        if f[0] == "region" and f[1] == "symbolic": symbolic = float(f[4]) / 1e6
        if f[0] == "region": regions[f[1]] = float(f[4]) / 1e6
        if f[0] in ("unknowns", "steps", "linear", "ordering"): head.setdefault(f[0], " ".join(f[1:]))
    line = [l for l in done.stderr.splitlines() if l.startswith("split")][-1]
    v = [float(x) for x in line.replace("{", " ").replace("}", " ").replace(",", " ").split()[1:]]
    ms = run / v[0]
    parts = " ".join(f"{p} {t * ms:.2f}" for p, t in zip(PARTS, v[1:]) if p != "-" and t)
    whole = sum(v[1 + k] for k in (0, 1, 2, 3, 4, 8, 9, 15)) * ms
    print(f"PARTS{os.environ.get('LABEL', '')} {name}: unknowns {head.get('unknowns')}, {' '.join(head.get('linear', '').split()[:1])} on {' '.join(head.get('ordering', '').split()[:1])}, run {run:.0f} ms, first run's symbolic region {symbolic:.1f}, second run's {whole:.1f} = {whole / run:.1%} | {parts}", flush=True)
    total = sum(regions.values()) or 1
    print("  shares of the first run: " + ", ".join(f"{k} {t / total:.1%}" for k, t in sorted(regions.items(), key=lambda e: -e[1]) if t > .002 * total), flush=True)
