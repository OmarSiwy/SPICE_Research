#!/usr/bin/env python3
"""Is a-timed's choice of factor right? One core, one machine, the three sides interleaved; the line stands in ideas/a-timed.cpp.

    python3 choice.py <case>[,<case>] [name=value ...]      REPEATS (5)

For each case the loop with the held factor, with the exact one and with the choice (medians, ms), what the choice was, from
which counts and which trial, and whether the line holds.
"""
import json
import os
import statistics
import subprocess
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "testbed"))
import cases  # noqa: E402

PROGRAM = os.environ.get("TESTBED_PROGRAM", os.path.join(cases.DATA, "build", "testbed"))
print(next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name")), flush=True)
wrong = []
for case in sys.argv[1].split(","):
    seconds, last = {"held": [], "exact": [], "auto": []}, {}
    for _ in range(int(os.environ.get("REPEATS", "5"))):
        for side in seconds:
            done = subprocess.run(["taskset", "-c", "0", PROGRAM, "tran", case, "ideas=a-timed", f"data={cases.DATA}", f"factor={side}", *sys.argv[2:]], capture_output=True, text=True)
            if done.returncode:
                raise SystemExit(done.stderr[-2000:])
            last[side] = json.loads(done.stdout)
            seconds[side].append(last[side]["notes"]["loop_s"])
    t = {side: statistics.median(v) * 1e3 for side, v in seconds.items()}
    n = last["auto"]["notes"]
    good = t["auto"] <= 1.1 * min(t["held"], t["exact"]) and (max(t["held"], t["exact"]) <= 1.1 * min(t["held"], t["exact"]) or bool(n["held"]) == (t["held"] < t["exact"]))
    wrong += [] if good else [case]
    kind = next((k for k in n if k.startswith("exact ")), "")
    print(f"{case:16s} held {t['held']:8.1f}  exact {t['exact']:8.1f} ({kind[6:]}, {n.get(kind, 0):.3g})  choice {t['auto']:8.1f} -> {'held' if n['held'] else 'exact'}"
          f" | counted: held {n['held_counted_us']:.0f} us, exact {n['exact_counted_us']:.0f}" + (f" | tried: held {n['held_tried_us']:.0f}, exact {n['exact_tried_us']:.0f}" if "held_tried_us" in n else " | not tried")
          + f" | set-up {last['auto']['notes']['setup_s'] * 1e3:.0f} ms | sweeps {last['held']['counts']['solves']} in {last['held']['counts']['iterations']} | {'holds' if good else 'FAILS'}", flush=True)
print("the line holds" if not wrong else "the line FAILS on " + " ".join(wrong))
