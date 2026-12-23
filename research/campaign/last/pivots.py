#!/usr/bin/env python3
"""ES-C8's census (ideas/lz-pivots.cpp) on every case: python3 ../campaign/last/pivots.py   (in research/testbed)

A line a case: operating points alone, then the first solution of every transient and all its later pivoted factors.
"""
import json, os, subprocess, sys
sys.path.insert(0, ".")
import cases, testbed  # noqa: E402

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
BUILD = os.environ.get("BUILD", f"{DATA}/build")
testbed.build() if hasattr(testbed, "build") else subprocess.run(["make", "-j4"], check=True)
known = json.load(open("cases.json"))
known = known.get("cases", known)
for bench in ("op", "tran"):
    print(f"{bench}: fresh factors; pairs of a pivoted factor over the diagonal's, worst and all; over a second order's, worst and all; over 2 times; pivots moved")
    for case in sorted(known):
        done = subprocess.run([f"{BUILD}/testbed", bench, case, f"data={DATA}", "ideas=ES-C8"], capture_output=True, text=True, timeout=1500)
        if done.returncode:
            if "no " not in done.stderr[-200:]: print(f"  {case:24} {done.stderr.strip()[-100:]}")
            continue
        n = json.loads(done.stdout).get("notes", {})
        if n:
            g = lambda k: n.get(k, 0)
            print(f"  {case:24} {g('pivoted factors'):4.0f}  {g('pairs over the diagonal' + chr(39) + 's, worst'):6.2f} {g('all pivoted over all diagonal'):6.2f}  "
                  f"{g('pairs over a second order' + chr(39) + 's, worst'):6.2f} {g('all pivoted over all ordered again'):6.2f}  {g('over 2 times'):4.0f}  {g('pivots off the diagonal, most'):6.0f}   {g('pairs of the diagonal' + chr(39) + 's, mean'):.3g} pairs", flush=True)
