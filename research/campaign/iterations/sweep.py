#!/usr/bin/env python3
"""One idea over the values of its options, a line a setting: savings at equal error by group, geometric means, and the
worst error at the defaults. `sweep.py <id> <name=v,v,..> ... --only <group> ... [--full] [--terms factors,solves,...]`"""
import argparse
import itertools
import sys

sys.dont_write_bytecode = True
import own  # noqa: E402
import cases  # noqa: E402
import price  # noqa: E402
import run  # noqa: E402
import testbed  # noqa: E402

parser = argparse.ArgumentParser(usage=__doc__)
parser.add_argument("id")
parser.add_argument("options", nargs="*")
parser.add_argument("--only", nargs="+", default=[])
parser.add_argument("--full", action="store_true")
parser.add_argument("--terms", default="factors,solve_entries,evaluation_work,time_1,time_16")
parser.add_argument("--each", action="store_true", help="a line a case too")
a = parser.parse_args()
cases.GROUPS.update(own.GROUPS)
cases.TRANSIENT = cases.TRANSIENT + tuple(own.GROUPS)
table = cases.GROUPS
own.need([c for g in a.only for c in (table[g][1 if a.full else 0] if g in table else [g])])
testbed.build()
own.keep_baselines()
prices, header = price.Prices(), testbed.headers()[a.id.split("+")[0]]
names = [o.split("=")[0] for o in a.options]
terms = a.terms.split(",")
print("at equal error: " + ", ".join(terms) + " | worst error at the defaults")
for values in itertools.product(*(o.split("=")[1].split(",") for o in a.options)):
    setting = dict(zip(names, values))
    a.set = []
    rows = [r for b in header["bench"].split(",") for r in run.rows_of(b.strip(), tuple(a.id.split("+")), prices, a, setting)]
    print(" ".join(f"{k}={v}" for k, v in setting.items()))
    def show(label, part):
        if any("refused" in r for r in part):
            print(f"  {label:18s} refused: " + next(r["refused"] for r in part if "refused" in r))
            return
        print(f"  {label:18s} " + " ".join(f"{run.geometric((r['equal'] or {}).get(t) for r in part):6.2f}" for t in terms) + f" | {max(r['error_ratio'] for r in part):5.2f}", flush=True)
    for group in dict.fromkeys(r["group"] for r in rows):
        part = [r for r in rows if r["group"] == group]
        if a.each:
            for r in part:
                show(r["case"], [r])
        show(group + ", mean", part)
