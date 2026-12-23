#!/usr/bin/env python3
"""SH-limit: iterations with and without ngspice's 100 K limiter on the thermal node (op/KILL.md)."""
import json, os, subprocess
OP = os.path.join(os.environ["TESTBED_DATA"], "build", "op")
def run(*o):
    try: return json.loads(subprocess.run([OP, *o], capture_output=True, text=True, timeout=60).stdout)
    except (json.JSONDecodeError, subprocess.TimeoutExpired): return {"how": "failed", "iterations": 0, "volts": {}}
for clamp in ([], ["rule=clamp", "bound=1"]):
    total, asked, plain, saved, other = [0, 0], [0, 0], [0, 0], [], 0
    print("clamp of 1 V on voltages" if clamp else "no clamp", "| K/W, supply, stack: hottest K | iterations without, with the limiter")
    for circuit in ("hot-1", "hot-3", "hot-10"):
        for stack in (0, 1):
            if (circuit == "hot-1") == bool(stack): continue        # side by side they are one transistor many times
            for supply in (1.2, 2.5):
                for rth in (1e2, 1e3, 5e3, 1e4, 2e4, 5e4):
                    r = [run(circuit, f"rth={rth}", f"supply={supply}", f"gate={supply}", f"stack={stack}", "print=1", *clamp, *t) for t in ([], ["thermal=100"])]
                    hot = [max((v for k, v in x["volts"].items() if k.startswith("t")), default=float("nan")) for x in r]
                    ok = [x["how"] != "failed" for x in r]
                    if all(ok): total[0] += r[0]["iterations"]; total[1] += r[1]["iterations"]
                    if all(ok) and hot[0] <= 300:
                        for k in (0, 1): asked[k] += r[k]["iterations"]; plain[k] += r[k]["how"] == "plain"
                    if ok[1] and not ok[0]: saved.append((circuit, rth, supply))
                    other += all(ok) and abs(hot[0] - hot[1]) > .01 * abs(hot[0]) + .1
                    print(f"  {circuit:7s} {rth:7.0f} {supply} {stack}: {hot[0]:8.1f} {hot[1]:8.1f} | {r[0]['iterations']:5d} {r[0]['how']:7s} {r[1]['iterations']:5d} {r[1]['how']}")
    print("  up to 300 K:", asked, "of them by plain Newton", plain, "| all, to 930 K:", total, "| only with the limiter:", saved, "| another answer:", other)
