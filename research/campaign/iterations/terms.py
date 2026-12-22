#!/usr/bin/env python3
"""Where the modelled time of a case goes: us an iteration by term on one core, ms of the loop by core count.
`terms.py [--with id,id] <case> ...`"""
import sys

sys.dont_write_bytecode = True
import own  # noqa: E402,F401
import price  # noqa: E402
import testbed  # noqa: E402

arguments = sys.argv[1:]
ideas = ()
if arguments[:1] == ["--with"]:
    ideas, arguments = tuple(arguments[1].split(",")), arguments[2:]
testbed.build()
full = price.Prices()
for case in arguments:
    result = testbed.run("tran", case, ideas, full, keep_rounds=True)
    c, n = result["counts"], result["counts"]["iterations"]
    print(f"{case:16s} {c['steps']:5d} steps {c['rounds']:5d} rounds {n:5d} systems | us a system: evaluation {(c['evaluations'] * full.evaluation + c['value_evaluations'] * full.values) / n:7.1f}"
          f" assembly {c['assembled'] * full.stamp / n:6.1f} factor {(c['factor_pairs'] * full.pair + c['factor_entries'] * full.entry) / n:7.1f} solve {c['solve_entries'] * full.solve / n:6.1f}"
          f" | loop ms on 1, 4, 16, 64: " + " ".join(f"{result['modelled'][k]:.1f}" for k in ("1", "4", "16", "64")))
