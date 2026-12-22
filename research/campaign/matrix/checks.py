#!/usr/bin/env python3
"""The checks of this folder's own programs: recycling on a small case known by hand and on a layout, the thinned inverse.

    python3 checks.py        counts and distances only, nothing timed
"""
import os
import subprocess

import judge

D, HERE = judge.DATA, judge.HERE
STOP = ["share=1e-5", "relative=1"]


def main():
    build = os.path.dirname(judge.BINARY)
    subprocess.run(["make", "-s", "-C", judge.TESTBED, f"BUILD={build}"], check=True)
    objects = [os.path.join(build, f) for f in sorted(os.listdir(build)) if f.endswith(".o") and not f.startswith("idea_")]
    klu = "/home/claude/work/r4/oracle/build/src/maths/KLU/.libs/libKLU.a"
    model = next(m for m in (os.path.join(D, "model"), "/home/claude/work/testbed-data/model") if os.path.exists(m))
    flags = ["-std=c++17", "-O3", "-march=native", "-fopenmp", "-ffp-contract=off"]
    has_main = [o for o in objects if b" T main" in subprocess.run(["nm", o], capture_output=True).stdout]
    parts = [o for o in objects if o not in has_main]
    own = [os.path.join(build, k + ".o") for k in ("fronts", "linear", "sparse_factor")]        # split has its own refuse()
    for name in ("recycle_check", "split"):
        subprocess.run(["g++", *flags, os.path.join(HERE, name + ".cpp"), *(parts if name == "recycle_check" else own), klu, os.path.join(model, "libmodel.so"),
                        f"-Wl,-rpath,{model}", "-lm", "-lpthread", "-o", os.path.join(D, name)], check=True)
    if not os.path.exists(os.path.join(D, "model")):
        os.symlink(model, os.path.join(D, "model"))
    print(subprocess.run([os.path.join(D, "recycle_check")], capture_output=True, text=True).stdout, flush=True)
    for case in ("digital_pll", "caravel_clocking"):
        judge.ready(case)
        order = os.path.join(HERE, "orders", case + ".metis.order")
        wave = os.path.join(D, "check.wave")
        dump = os.path.join(D, case + ".check.dump")
        for keep in (0, 2, 4, 6, 8):
            r = judge.simulate(case, "mx-incomplete,ce-publish", [*STOP, "incomplete=1e-3", f"recycle={keep}"], wave)
            print(case, "recycle", keep, r.get("refused") or (r["counts"]["iterations"], r["counts"]["factors"], r["counts"]["solves"], r["notes"]), flush=True)
        judge.simulate(case, "mx-incomplete,ce-publish", [*STOP, "incomplete=1e-3", f"dump={dump}", "dump_at=200"], wave)
        for cut in ("0", "1e-6", "1e-4", "1e-3"):
            r = subprocess.run([os.path.join(D, "split"), dump, "1e-3", "1,2,4", order, cut], capture_output=True, text=True)
            print(case, "inverse cut", cut, r.stdout, r.stderr, flush=True)


if __name__ == "__main__":
    os.makedirs(os.path.join(D, "cases"), exist_ok=True)
    main()
