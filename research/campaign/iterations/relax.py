#!/usr/bin/env python3
"""Relaxation against Newton on the same steps: sweeps, work, dependent path. `relax.py <case,case> '<name=value ...>' ...`
Newton's side is ngspice's loop as priced on 1 and 16 cores; a card pays `eval` us for every dependent evaluation."""
import sys

sys.dont_write_bytecode = True
import own  # noqa: E402
import cases  # noqa: E402
import price  # noqa: E402
import testbed  # noqa: E402

EVAL = 26  # us of one dependent evaluation launch on an H100: 24 for the kernel, 2.1 for the queued launch (08-gpu.md)
cases.GROUPS.update(own.GROUPS)
names = sys.argv[1].split(",")
own.need(names)
testbed.build()
own.keep_baselines()
prices = price.Prices()
print(f"{'case':12s} {'options':34s} blocks depth largest | sweeps mean most to_1mV | evals x | work ms, /16+path ms (Newton 1, 16 cores) | waves (Newton rounds) card ms (Newton's evaluation alone) | added error of ngspice's")
for case in names:
    base = testbed.run("tran", case, (), prices)
    for text in sys.argv[2:]:
        try:
            r = testbed.run("tran", case, ("r5w-order",), prices, **dict(o.split("=") for o in text.split()))
        except testbed.Refused as why:
            print(f"{case:12s} {text:34s} refused: {why}")
            continue
        n, b = r["notes"], base["counts"]
        print(f"{case:12s} {text:34s} {n['blocks']:6.0f} {n['depth']:5.0f} {n['largest']:7.0f} | {n['sweeps']:11.2f} {n['most_sweeps']:4.0f} {n['sweeps_to_1mV']:6.2f} | {r['counts']['evaluations'] / b['evaluations']:7.2f} |"
              f" {n['total_us'] / 1e3:8.1f} {n['total_us'] / 16e3 + n['longest_us'] / 1e3:8.2f} ({base['modelled']['1']:.1f}, {base['modelled']['16']:.1f}) | {n['waves']:6.0f} ({b['rounds']}) {n['waves'] * EVAL / 1e3:7.1f} ({b['rounds'] * EVAL / 1e3:.1f}) |"
              f" total error {r['error']['worst'] / base['error']['worst']:.4f} {r['error']['rms'] / base['error']['rms']:.4f}", flush=True)
