#!/usr/bin/env python3
"""The accuracy class of an idea (CAMPAIGN.md): at the default tolerances, case by case, its error over ngspice's, worst
node and time and rms apart, with the counts there.

    classes.py <id>[+<id>] [name=value ...] --on <group or case> ... [--full] [--scales 1,0.5,2] [--quiet]

`spread` is how far ngspice's own error moves when its tolerances move by 1%: a ratio inside it is the same error.
A case over 1 + spread in either norm makes the idea `worse`."""
import argparse
import math
import sys

sys.dont_write_bytecode = True
import own  # noqa: E402
import cases  # noqa: E402
import price  # noqa: E402
import testbed  # noqa: E402

parser = argparse.ArgumentParser(usage=__doc__)
parser.add_argument("ids")
parser.add_argument("options", nargs="*")
parser.add_argument("--on", nargs="+", default=["quiet", "busy", "gain", "break"])
parser.add_argument("--full", action="store_true")
parser.add_argument("--scales", default="1")
parser.add_argument("--no-spread", action="store_true")
a = parser.parse_args()
cases.GROUPS.update(own.GROUPS)
groups = cases.GROUPS
names = list(dict.fromkeys(c for g in a.on for c in (groups[g][1 if a.full else 0] if g in groups else [g])))
own.need(names)
testbed.build()
own.keep_baselines()
prices, ideas, setting = price.Prices(), tuple(a.ids.split("+")), dict(o.split("=", 1) for o in a.options)
print(f"{'+'.join(ideas)} {' '.join(a.options)}\n{'case':16s} scale | iterations a step | fewer: rounds iters evals factors solves entries |   worst     rms  spread | notes")
worse, total = [], {}
for scale in (float(s) for s in a.scales.split(",")):
    near = [] if a.no_spread else [scale * .99, scale * 1.01]
    jobs = [((("tran"), c, who, prices), {**(setting if who else {}), "scale": s}) for c in names for who, s in [((), scale), (ideas, scale)] + [((), s) for s in near]]
    out = testbed.many(jobs)
    width = 2 + len(near)
    for k, case in enumerate(names):
        base, idea, *other = out[width * k:width * (k + 1)]
        if "refused" in idea:
            print(f"{case:16s} {scale:5g} | refused: {idea['refused']}")
            worse.append(case)
            continue
        b, i = base["counts"], idea["counts"]
        ratio = lambda t: testbed.ratio(b[t], i[t])
        error = {n: idea["error"][n] / base["error"][n] for n in ("worst", "rms")}
        spread = max([abs(o["error"][n] / base["error"][n] - 1) for o in other for n in ("worst", "rms")], default=0)
        bad = any(e > 1 + max(spread, 5e-4) for e in error.values())
        if bad:
            worse.append(case)
        evaluations = testbed.ratio(b["evaluations"] + .75 * b["value_evaluations"], i["evaluations"] + .75 * i["value_evaluations"])
        fewer = [ratio("rounds"), ratio("iterations"), evaluations, ratio("factors"), ratio("solves"), ratio("solve_entries")]
        for t, v in zip(("rounds", "iterations", "evaluations", "factors", "solves", "entries"), fewer):
            total.setdefault(t, []).append(v)
        notes = " ".join(f"{n}={v:g}" for n, v in idea["notes"].items() if n != "levels")
        print(f"{case:16s} {scale:5g} | {b['iterations'] / b['steps']:6.2f} {i['iterations'] / i['steps']:8.2f}  | " + " ".join(f"{v:6.2f}" for v in fewer) +
              f" | {error['worst']:7.4f} {error['rms']:7.4f} {spread:7.4f} | {'WORSE ' if bad else ''}{notes}", flush=True)
print("geometric mean: " + " ".join(f"{t} {math.exp(sum(math.log(v) for v in vs) / len(vs)):.2f}" for t, vs in total.items() if all(0 < v < math.inf for v in vs)))
print("class: " + ("worse on " + ", ".join(dict.fromkeys(worse)) if worse else "no worse on every case run"))
