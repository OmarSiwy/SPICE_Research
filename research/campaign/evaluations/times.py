#!/usr/bin/env python3
"""Modelled time of sets of ideas on one case at ngspice's default tolerances (prices.json; no set-up), each set beside ngspice's own loop.
    times.py <case,...> <set> [<set> ...]     a set: idea,idea[:name=value[:name=value]]
Last columns: the share of the accuracy limit used, and the counts the time comes from."""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import price  # noqa: E402
import testbed  # noqa: E402

prices, known = price.Prices(), testbed.headers()
for case in sys.argv[1].split(","):
    base = testbed.run("tran", case, (), prices, added=1)
    b = base["modelled"]
    print(f"{case}: ngspice's loop with our kernels, ms on 1, 4, 16, 64 cores, card: " + " ".join(f"{b[k]:.1f}" for k in b), flush=True)
    for text in sys.argv[2:]:
        names, *options = text.split(":")
        ideas = tuple(names.split(","))
        try:
            r = testbed.run("tran", case, ideas, prices, added=1, **dict(o.split("=", 1) for o in options))
        except testbed.Refused as why:
            print(f"  {text:64s} refused: {why}")
            continue
        m, c = r["modelled"], r["counts"]
        a = testbed.accuracy(base, r, testbed.own_steps(known[i] for i in ideas))
        print(f"  {text:64s} " + " ".join(f"{b[k] / m[k]:6.2f}x" for k in m) + f" | {a['grid']} {a['share']:.3f} | evaluations {c['evaluations']} systems {c['iterations']} rounds {c['rounds']} pairs {c['factor_pairs'] / max(1, base['counts']['factor_pairs']):.2f}", flush=True)
