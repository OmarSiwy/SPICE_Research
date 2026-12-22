#!/usr/bin/env python3
"""ngspice at its most accurate, as the truth for an accuracy test (the owner's question, 2026-12-22).

    python3 truth.py <case>...      needs this folder's build.sh done; counts and errors, no times

The step is capped at 1, 1/2, 1/4 and 1/8 ps and Newton solved to 1e-9 of a volt's scale and below, with the truncation
test off so that the cap alone sets the grid. The answer moves four times less at each halving, as the trapezoid's
second order says; the last two runs then give the answer at a step of zero (Richardson), and the last two such answers
say how sure it is: 2 to 8 uV at worst where defaults err by 7 to 69 mV. Below 1/8 ps the rounding of C/h stops Newton.
It is still ngspice's model and ngspice's loop: a second truth from our own core must agree before it counts."""
import os, sys, time, math
import compare as c
from bisect import bisect_right
WORK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "zig-out", "truth"); os.makedirs(WORK, exist_ok=True)
TIGHT = " reltol=1e-9 vntol=1e-12 abstol=1e-15 chgtol=1e-20 trtol=1e9 itl4=200"

def ng(d, name, tag, h=None):
    out = f"{WORK}/{name}-{tag}.dat"; deck = d.ngspice_deck(out)
    if h:
        deck = deck.replace(".options klu", ".options klu" + TIGHT)
        a = d.analysis; plain = f"tran {a[1]!r} {a[2]!r}"
        assert plain in deck; deck = deck.replace(plain, plain + f" 0 {h!r}")
    t = time.time(); r = c.run_ngspice(c.NGSPICE, deck, WORK, f"{name}-{tag}")
    rows = []
    for l in open(out):
        try: rows.append([float(x) for x in l.split()])
        except ValueError: pass
    return rows, time.time() - t

def cubic(rows, times, t, k):
    i = min(max(bisect_right(times, t) - 2, 0), len(times) - 4)
    s = 0.0
    for a in range(i, i + 4):
        w = 1.0
        for b in range(i, i + 4):
            if a != b: w *= (t - times[b]) / (times[a] - times[b])
        s += w * rows[a][k]
    return s

def dist(ref, rows, corners):
    times = [r[0] for r in ref]; worst = 0; sq = 0; n = 0
    for r in rows:
        if any(abs(r[0] - x) < 4e-13 for x in corners): continue  # no cubic across a source corner
        for k in range(1, len(r)):
            e = abs(cubic(ref, times, r[0], k) - r[k]); worst = max(worst, e); sq += e * e; n += 1
    return worst, math.sqrt(sq / n)

cases = c.load() if not hasattr(c, "CASES") else c.CASES
for name in sys.argv[1:]:
    d = cases[name]; d = d() if callable(d) else d
    d = d[0] if isinstance(d, tuple) else d
    if d.watch is None:
        w = c.watch_swinging(d, WORK, name)
        if w: d.watch = w
    base, _ = ng(d, name, "default")
    corners = set()
    for s in d.sources:
        kind, v = s[3]
        if kind == "pulse":
            lo, hi, td, tr, tf, pw, per = v
            for p in range(int(d.analysis[2] / per) + 2):
                for x in (0, tr, tr + pw, tr + pw + tf): corners.add(td + p * per + x)
    global_ = globals()
    runs = []
    for h in (1e-12, 5e-13, 2.5e-13, 1.25e-13):
        for vn, ab in ((1e-12, 1e-15), (1e-12, 1e-14), (1e-11, 1e-13), (1e-10, 1e-12)):
            global_["TIGHT"] = f" reltol=1e-9 vntol={vn} abstol={ab} chgtol=1e-20 trtol=1e9 itl4=200"
            rows, secs = ng(d, name, f"h{h:g}", h)
            if rows and rows[-1][0] > 0.999 * d.analysis[2]: break
        else: print(name, h, "no setting finishes"); break
        runs.append(rows)
        extra = ""
        if len(runs) > 1:
            w, r = dist(rows, runs[-2][::3], corners); extra = f"  moved from the last by worst {w*1e6:.3f} uV, rms {r*1e6:.3f}"
        print(f"{name} h={h*1e12:g} ps, abstol {ab:g}: {len(rows)} points, {secs:.1f} s{extra}", flush=True)
    # Second order in h: the last two runs give the answer at h = 0 but for fourth-order terms.
    def richardson(coarse, fine):
        ct = [r[0] for r in coarse]
        return [[r[0]] + [r[k] + (r[k] - cubic(coarse, ct, r[0], k)) / 3 for k in range(1, len(r))] for r in fine]
    best = richardson(runs[-2], runs[-1]); before = richardson(runs[-3], runs[-2])
    w, r = dist(best, before[::3], corners); print(f"{name} TRUTH: the last two extrapolations differ by worst {w*1e6:.3f} uV, rms {r*1e6:.4f} uV", flush=True)
    core = c.run_core("release", d.core_text(), WORK, name, 1)
    for who, rows in (("ngspice default", base), ("our core", core["rows"])):
        w, r = dist(best, rows, corners); print(f"{name} {who}: {len(rows)} points; worst {w*1e3:.5f} mV, rms {r*1e3:.6f} mV", flush=True)
