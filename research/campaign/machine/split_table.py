#!/usr/bin/env python3
"""The split jobs' lines as a table: ns a transistor evaluated, by part, medians of the paired repeats; and what width 8
gives the evaluate region and the whole run against the width the plan chooses.   split_table.py <log of remote.sh show>"""
import collections, re, statistics, sys
SIZE = {"tran_chain_100": 100, "tran_chain_1k": 1000, "tran_chain_10k": 10000, "logic_1k": 1046, "logic_10k": 10444, "tran_post_2k": 2000}
PARTS = ["gather", "limit", "kernel, whole vectors", "kernel, partial", "carry"]
host, rows, answers = None, collections.defaultdict(list), collections.defaultdict(dict)
flush = lambda: None
def report():
    if not rows: return
    print(f"\n{host}\n  {'case':16s}{'width':>6s}" + "".join(f"{p.split(',')[-1].strip()[:9]:>10s}" for p in PARTS) + f"{'other':>8s}{'region':>8s} | limitedLanes, ns a transistor | region, run against w4 (paired)")
    for case in dict.fromkeys(c for c, _ in rows):
        # Counter 7 holds every library call's elements, `accept` after each accepted step among them: taken off here.
        accepted = answers[case]["steps"] * SIZE[case]
        for width in ("w8", "w4", "w2"):
            got = rows[case, width]
            if not got: continue
            med = lambda f: statistics.median(f(*g) for g in got)
            four = rows[case, "w4"]
            region = statistics.median(a[2][5] / b[2][5] for a, b in zip(got, four)); run = statistics.median(a[0] / b[0] for a, b in zip(got, four))
            ns = lambda t: (lambda run_ns, ticks, v: v[t] * run_ns / ticks / (v[7] - accepted))
            parts = [med(ns(t)) for t in range(5)]
            whole = med(ns(5))
            print(f"  {case:16s}{width:>6s}" + "".join(f"{p:10.1f}" for p in parts) + f"{whole - sum(parts):8.1f}{whole:8.1f} | {med(ns(10)):6.1f} | x{region:.3f} x{run:.3f}   partial vectors {med(lambda a, b, v: v[9] / (v[8] + v[9])):.0%}, region {med(lambda a, b, v: v[5] / b):.0%} of the run, limitedLanes {med(lambda a, b, v: v[10] / b):.1%}; the probe's region is x{answers[case].get(width, 0) / med(lambda a, b, v: v[5] * a / b):.2f} of it")
for line in open(sys.argv[1]):
    if line.startswith("--- job"): report(); rows.clear(); answers.clear()
    m = re.match(r"Model name:\s+(.*)", line)
    if m: host = m[1]
    f = line.split()
    if line.startswith("SPLIT ") and "split" in f:
        rows[f[1], f[2]].append((float(f[4]), float(f[6]), [float(x) for x in f[7:]]))
    if line.startswith("ANSWER "):                           # steps accepted; the probe's own evaluate region: calls, items, ns (first run)
        if f[3] == "steps": answers[f[1]]["steps"] = int(f[5])
        if f[3:5] == ["region", "evaluate"]: answers[f[1]][f[2]] = float(f[7])
report()
