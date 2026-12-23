#!/usr/bin/env python3
"""run.py's class for cases outside its list, at the default tolerances only: its own rule (testbed.accuracy) on ngspice's
testbed run and on a variant of couple.py's.

    python3 ../campaign/card/classes.py <case> <width> <by> [name=value ...]        in research/testbed
"""
import json, os, subprocess, sys
sys.path.insert(0, os.getcwd()); sys.dont_write_bytecode = True
import testbed  # noqa: E402
if subprocess.run(["make", "-q", f"DATA={testbed.DATA}"], capture_output=True).returncode: sys.exit("the program is older than its source: make first")
case, width, by, *more = sys.argv[1:]
def run(options):
    done = subprocess.run([testbed.PROGRAM, "tran", case, f"data={testbed.DATA}", "added=1"] + options, capture_output=True, text=True)
    if done.returncode: sys.exit(done.stderr[-300:])
    d = json.loads(done.stdout); print(f"{case}: {d['counts']['steps']} steps, {d['counts']['rejected']} rejected, {d['counts']['rounds']} rounds, {int(d['notes'].get('applications', 0))} applications; grid moved {d.get('grid_moved')}, from ngspice {d.get('from_ngspice')}, error {d.get('error')}, added {d.get('added')}", flush=True); return d
base = run([])
if by == "-": sys.exit()
if any(base["counts"][k] != 0 for k in ("not_converged",)): print("ngspice's own run did not converge everywhere")
idea = run(["ideas=r5w-W,cg-couple,ce-publish", f"width={width}", f"by={by}", "strict=1", "stop=1e-3"] + more)
if "error" not in base:                             # a layout on a runner: no fine run there, so ngspice's own distance alone, the stricter half
    zero = {"worst": 0.0, "rms": 0.0}
    for d in (base, idea): d["error"], d["error_at_fine"] = zero, {"worst": 1.0, "rms": 1.0}
a = testbed.accuracy(base, idea); print(f"{case} W {width} {by} {' '.join(more)}: {a}; {'NO WORSE' if a['share'] <= 1 else 'WORSE'}")
