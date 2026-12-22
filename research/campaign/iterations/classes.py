#!/usr/bin/env python3
"""The accuracy class of an idea (CAMPAIGN.md, 22 Dec 11:45), case by case, with its counts.

    classes.py <id>[+<id>] [name=value ...] --on <group or case> ... [--full] [--scales 1,0.5,2]

`of limit` is testbed.accuracy: how much of what it may add the idea adds, over 1 is `worse`. `grid` marks a case where
the idea moved the steps and the total decides. Other scales than 1 have only the total."""
import argparse
import json
import math
import os
import sys
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True
import own  # noqa: E402
import cases  # noqa: E402
import price  # noqa: E402
import testbed  # noqa: E402

parser = argparse.ArgumentParser(usage=__doc__)
parser.add_argument("ids")
parser.add_argument("options", nargs="*")
parser.add_argument("--on", nargs="+", default=["quiet", "busy", "gain", "attack", "break"])
parser.add_argument("--full", action="store_true")
parser.add_argument("--scales", default="1")
a = parser.parse_args()
cases.GROUPS.update(own.GROUPS)
groups = cases.GROUPS
names = list(dict.fromkeys(c for g in a.on for c in (groups[g][1 if a.full else 0] if g in groups else [g])))
own.need(names)
testbed.build()
own.keep_baselines()
prices, ideas, setting = price.Prices(), tuple(i for i in a.ids.split("+") if i), dict(o.split("=", 1) for o in a.options)


def run(case, who, options):
    path = own.baseline_path("added", case, options)
    if not who and os.path.exists(path):
        return json.load(open(path))
    try:
        result = testbed.run("tran", case, who, prices, **options, **({"added": 1} if float(options["scale"]) == 1 else {}))
    except testbed.Refused as why:
        return {"refused": str(why)}
    if not who:
        json.dump(result, open(path, "w"))
    return result


print(f"{'+'.join(ideas)} {' '.join(a.options)}\n{'case':16s} scale | iterations a step | fewer: rounds iters evals factors solves entries | of limit, of ngspice's | total: worst  rms | notes")
worse, total = [], {}
for scale in (float(s) for s in a.scales.split(",")):
    with ThreadPoolExecutor(2) as pool:
        runs = list(pool.map(lambda job: run(*job), [(c, who, {**(setting if who else {}), "scale": scale}) for c in names for who in ((), ideas)]))
    for k, case in enumerate(names):
        base, idea = runs[2 * k], runs[2 * k + 1]
        if "refused" in idea or "refused" in base:
            print(f"{case:16s} {scale:5g} | refused: {idea.get('refused')} (ngspice: {base.get('refused')})")
            worse.append(case)
            continue
        b, i = base["counts"], idea["counts"]
        ratio = lambda t: testbed.ratio(b[t], i[t])
        whole = {n: idea["error"][n] / base["error"][n] for n in ("worst", "rms")}
        judged = testbed.accuracy(base, idea) if "added" in base else {"grid": "?", "share": max(whole.values()), "total": max(whole.values())}
        moved, bad = judged["grid"] == "moved", judged["share"] > 1
        if bad:
            worse.append(case)
        evaluations = testbed.ratio(b["evaluations"] + .75 * b["value_evaluations"], i["evaluations"] + .75 * i["value_evaluations"])
        fewer = [ratio("rounds"), ratio("iterations"), evaluations, ratio("factors"), ratio("solves"), ratio("solve_entries")]
        for t, v in zip(("rounds", "iterations", "evaluations", "factors", "solves", "entries"), fewer):
            total.setdefault(t, []).append(v)
        notes = " ".join(f"{n}={v:g}" for n, v in idea["notes"].items() if n != "levels")
        print(f"{case:16s} {scale:5g} | {b['iterations'] / b['steps']:6.2f} {i['iterations'] / i['steps']:8.2f}  | " + " ".join(f"{v:6.2f}" for v in fewer) +
              f" | {judged['share']:8.3f} {idea['added']['worst'] / base['added']['worst'] if 'added' in idea and 'added' in base else float('nan'):8.3f} | {whole['worst']:7.4f} {whole['rms']:7.4f} | {'WORSE ' if bad else ''}{'grid ' if moved else ''}{notes}", flush=True)
print("geometric mean: " + " ".join(f"{t} {math.exp(sum(math.log(v) for v in vs) / len(vs)):.2f}" for t, vs in total.items() if all(0 < v < math.inf for v in vs)))
print("class: " + ("worse on " + ", ".join(dict.fromkeys(worse)) if worse else "no worse on every case run"))
