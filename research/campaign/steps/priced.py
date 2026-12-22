#!/usr/bin/env python3
"""Modelled time of a run at the default tolerances (testbed/price.py): 1, 4, 16, 64 cores and an H100, in ms.

    TESTBED_DATA=<own folder> python3 priced.py <case> <ideas or -> [name=value ...] [/ <ideas> ...] ...

The prices are measured rows (testbed/prices.json); the loop alone, no set-up. A step of a Rosenbrock method logs one round
an evaluation, its factor and solves with the last.
"""
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import price  # noqa: E402
import testbed  # noqa: E402

prices, case = price.Prices(), sys.argv[1]
without = {term: price.Prices(without=(term,)) for term in ("evaluation", "factor", "solve", "barrier")}
print(f"{case}: ms on 1, 4, 16, 64 cores, H100 | rounds, factors, solves, Mpairs a factor | share of 16 cores' time")
for words in (w.split() for w in " ".join(sys.argv[2:]).split("/")):
    r = testbed.run("tran", case, () if words[0] == "-" else tuple(words[0].split(",")), prices, keep_rounds=True, **dict(w.split("=", 1) for w in words[1:]))
    c, m = r["counts"], r["modelled"]
    share = {k: 1 - price.modelled(p, r["rounds"], r["size"], c["steps"] + c["rejected"])["16"] / 1e3 / m["16"] for k, p in without.items()}
    print(f"  {' '.join(words):28s} " + " ".join(f"{m[k]:8.2f}" for k in ("1", "4", "16", "64", "card")) + f" | {c['rounds']:6d} {c['factors']:6d} {c['solves']:6d} {c['factor_pairs'] / max(1, c['factors']) / 1e6:7.3f} | " + ", ".join(f"{k} {100 * v:.0f}%" for k, v in share.items()), flush=True)
