#!/usr/bin/env python3
"""The share of its accuracy limit an idea uses, by case, over a list of settings: share.py <case,...> <idea,...> <name=v1,v2,...> [name=value ...]
One line a setting: the worst case, how many are over, and the evaluations and systems saved, least and mean. -v prints every case."""
import math
import os
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import testbed  # noqa: E402

arguments = [a for a in sys.argv[1:] if a != "-v"]
names, ideas = arguments[0].split(","), tuple(i for i in arguments[1].split(",") if i)
swept, _, values = (arguments[2] if len(arguments) > 2 else "scale=1").partition("=")
own = testbed.own_steps(testbed.headers()[i] for i in ideas)
fixed = dict(a.split("=", 1) for a in arguments[3:])


def run(case, who, options):
    try:
        return testbed.run("tran", case, who, None, added=1, **options)
    except testbed.Refused as why:
        return {"refused": str(why)}


with ThreadPoolExecutor(int(os.environ.get("JOBS", 2))) as pool:
    base = dict(zip(names, pool.map(lambda c: run(c, (), {}), names)))
    for value in values.split(","):
        rows = dict(zip(names, pool.map(lambda c: run(c, ideas, {**fixed, swept: value}), names)))
        judged = {}
        for c, r in rows.items():
            if "refused" in r:
                print(f"    {c} refused: {r['refused']}")
                continue
            a = testbed.accuracy(base[c], r, own)
            save = lambda t: base[c]["counts"][t] / max(1, r["counts"][t])
            judged[c] = a["share"], save("evaluations"), save("iterations")
            if "-v" in sys.argv:
                audit = {k[6:]: float(f"{v:.3g}") for k, v in r["notes"].items() if k.startswith("audit")}
                print(f"    {c:20s} {a['grid']:5s} share {a['share']:7.3f} total {a['total']:.4f} evaluations {save('evaluations'):6.2f}x systems {save('iterations'):5.2f}x rounds {base[c]['counts']['rounds'] / r['counts']['rounds']:5.2f}x {audit or ''}")
        worst = max(judged, key=lambda c: judged[c][0])
        mean = lambda k: math.exp(sum(math.log(j[k]) for j in judged.values()) / len(judged))
        print(f"{'+'.join(ideas)} {swept}={value} {' '.join(arguments[3:])}: worst {worst} {judged[worst][0]:.3f} of the limit, over on {sum(j[0] > 1 for j in judged.values())} of {len(judged)}; "
              f"evaluations least {min(j[1] for j in judged.values()):.2f}x mean {mean(1):.2f}x; systems least {min(j[2] for j in judged.values()):.2f}x mean {mean(2):.2f}x", flush=True)
