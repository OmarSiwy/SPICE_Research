#!/usr/bin/env python3
"""ci-relax on some cases, the notes in columns: `loads.py <case,case> '<name=value ...>' ...`"""
import sys
import time

sys.dont_write_bytecode = True
import own  # noqa: E402
import cases  # noqa: E402
import price  # noqa: E402
import testbed  # noqa: E402

cases.GROUPS.update(own.GROUPS)
names = sys.argv[1].split(",")
own.need(names)
testbed.build()
prices = price.Prices()
SHOWN = "blocks largest mesh depth sweeps_of_steps moved mesh_factors mesh_solves fill ms_1 ms_16 ms_16_barriers ms_32 ms_32_barriers path_ms".split()
print(f"{'case':16s} {'options':22s} of limit | total worst, rms | evals fewer | ngspice's loop ms on 1, 16 | " + " ".join(SHOWN))
for case in names:
    base = None
    path = own.baseline_path("added", case, {"scale": 1})
    try:
        import json
        base = json.load(open(path))
    except OSError:
        base = testbed.run("tran", case, (), prices, added=1, scale=1.0)
        json.dump(base, open(path, "w"))
    for text in sys.argv[2:]:
        try:
            r = testbed.run("tran", case, ("ci-relax",), None, added=1, **dict(o.split("=") for o in text.split()))
        except testbed.Refused as why:
            print(f"{case:16s} {text:22s} refused: {why}", flush=True)
            continue
        judged = testbed.accuracy(base, r)
        print(f"{case:16s} {text:22s} {judged['share']:7.3f}{'g' if judged['grid'] == 'moved' else ' '} | {r['error']['worst'] / base['error']['worst']:.4f} {r['error']['rms'] / base['error']['rms']:.4f} | {base['counts']['evaluations'] / r['counts']['evaluations']:5.2f} | {base['modelled']['1']:.1f} {base['modelled']['16']:.1f} | "
              + " ".join(f"{r['notes'].get(n, 0):.4g}" for n in SHOWN) + " | " + " ".join(f"{n[10:]}:{int(v)}" for n, v in r["notes"].items() if n.startswith("blocks_to_")), flush=True)
