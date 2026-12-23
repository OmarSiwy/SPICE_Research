#!/usr/bin/env python3
"""Oracle fixtures from ngspice ASCII rawfiles.

usage: fixtures.py OUT.json NAME=default_tag[,other_tag...] ...
For every NAME: operating-point values of the first tag, waveform samples of every
saved vector at 9 evenly spaced times (linear interpolation on ngspice's own grid),
and the largest |difference| between the first tag and each other tag over the
union of both time grids.
"""
import bisect
import json
import os
import sys

RAW = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "raw")


def read_raw(path):
    names, vals = [], []
    with open(path) as f:
        lines = f.read().split("\n")
    i = 0
    nv = npnt = 0
    while i < len(lines):
        ln = lines[i]
        if ln.startswith("No. Variables:"):
            nv = int(ln.split(":")[1])
        elif ln.startswith("No. Points:"):
            npnt = int(ln.split(":")[1])
        elif ln.startswith("Variables:"):
            for k in range(nv):
                names.append(lines[i + 1 + k].split()[1])
            i += nv
        elif ln.startswith("Values:"):
            toks = " ".join(lines[i + 1:]).split()
            p = 0
            for _ in range(npnt):
                p += 1                       # point index
                vals.append([float(toks[p + k]) for k in range(nv)])
                p += nv
            break
        i += 1
    cols = {n: [r[k] for r in vals] for k, n in enumerate(names)}
    return names, cols


def interp(t, y, x):
    j = bisect.bisect_right(t, x)
    if j <= 0:
        return y[0]
    if j >= len(t):
        return y[-1]
    t0, t1 = t[j - 1], t[j]
    if t1 == t0:
        return y[j]
    return y[j - 1] + (y[j] - y[j - 1]) * (x - t0) / (t1 - t0)


def main(argv):
    out = {}
    for spec in argv[2:]:
        name, tags = spec.split("=")
        tags = tags.split(",")
        base = tags[0]
        meta = json.load(open(f"{RAW}/{base}.json"))
        names, cols = read_raw(f"{RAW}/{base}.raw")
        t = cols["time"]
        tstop = t[-1]
        times = [tstop * k / 8 for k in range(9)]
        entry = {"tag": base, "deck": meta["deck"], "options": meta["opts"], "solver": meta["solver"], "tran": meta["tran"],
                 "points": len(t), "op_values": meta.get("op_values", {}), "sample_times": times, "samples": {}, "compare": {}}
        for n in names:
            if n == "time":
                continue
            entry["samples"][n] = [interp(t, cols[n], x) for x in times]
        for other in tags[1:]:
            om = json.load(open(f"{RAW}/{other}.json"))
            on, oc = read_raw(f"{RAW}/{other}.raw")
            ot = oc["time"]
            grid = sorted(set(t) | set(ot))
            worst, worst_at, worst_sig = 0.0, 0.0, ""
            for n in names:
                if n == "time" or n not in oc:
                    continue
                for x in grid:
                    d = abs(interp(t, cols[n], x) - interp(ot, oc[n], x))
                    if d > worst:
                        worst, worst_at, worst_sig = d, x, n
            opd = max([abs(meta.get("op_values", {}).get(k, 0) - v) for k, v in om.get("op_values", {}).items()] or [0.0])
            entry["compare"][other] = {"options": om["opts"], "solver": om["solver"], "points": len(ot), "max_abs_diff_V": worst,
                                       "at_time": worst_at, "signal": worst_sig, "op_max_abs_diff_V": opd,
                                       "final_abs_diff_V": max(abs(cols[n][-1] - oc[n][-1]) for n in names if n != "time" and n in oc)}
        out[name] = entry
    json.dump(out, open(argv[1], "w"), indent=1)
    for name, e in out.items():
        print(f"{name}: {e['deck']} opts={e['options']} solver={e['solver']} points={e['points']}")
        for k, v in list(e["op_values"].items())[:12]:
            print(f"   OP {k} = {v:.9g}")
        for n, s in list(e["samples"].items())[:4]:
            print("   " + n + " @ t=k*T/8: " + " ".join(f"{x:.6f}" for x in s))
        for o, c in e["compare"].items():
            print(f"   vs {o} opts={c['options']} {c['solver']} points={c['points']}: max|d|={c['max_abs_diff_V']:.3e} V on {c['signal']} at t={c['at_time']:.4g}; final {c['final_abs_diff_V']:.3e}; OP {c['op_max_abs_diff_V']:.3e}")


if __name__ == "__main__":
    main(sys.argv)
