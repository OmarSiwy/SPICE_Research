#!/usr/bin/env python3
"""The bound of every step rule under the trapezoid: the engine runs on points spread beforehand by the careful answer (README.md, the second line).

    python3 known.py run <out.jsonl> [circuit ...]      $DRIVER is the program built with trial.patch
    python3 known.py judge <out.jsonl> <front.jsonl>
    python3 known.py check                              the spreading itself, on waves whose best points are known by hand

A step of the trapezoid errs by h^3/12 of the third derivative, one of backward Euler by h^2/2 of the second. Every step gets the same error: for a sum of
errors c h^3 at a given count of points that is the least there is. The norm over the nodes, each over its swing, is the root mean square or the largest;
both are tried. Behind a corner stands one step of backward Euler, as in the engine, of the same error as the rest.
What it is not: errors that die out before the end weigh as much here as those that stay, so a goal at one instant might still do better.
"""
import collections
import json
import multiprocessing
import os
import re
import sys
import tempfile

import numpy as np

import front

NAMES = "logic_1k logic_1k_t50 tran_chain_1k adder_monte_carlo cell_corners clocktree logic_1k_rc mesh_600 tran_post_2k bus_32 sram_1k latch strongarm_offset opamp_loop opamp_two_stage chain_analog sampler_1k crossing ring_1k ring_pss_1k soi_ring ecl_chain_1k asap7_500".split()
PARTS, GROWTH = (.15, .25, .4, .6, .85, 1.2), 3.
# After the first reading. Its error fell as 1 / points: the charge current that backward Euler leaves behind a corner is wrong, and the long steps behind it carry
# that on. So the start is a share of the step of equal error, and the third derivative is blended with an even grid, `blend` times its mean; inf is even.
# The least over all of them is taken for each circuit by hindsight, which can only flatter the idea.
STARTS, BLENDS, WIDE = (1., .3, .1), (0., .1, 1., np.inf), (.3, .5, .7, .9, 1.1)


def curves(t, x, at, longest):
    """Middles of an even mesh in each stretch between corners, and there the norms of the second and third derivatives: (rms, largest) x (second, third).

    By a cubic fitted to the points within a sixth of `longest` either side, none across a corner: a careful run restarts behind a corner with steps so
    short that a divided difference there is its rounding and nothing else (the first run of this program was void for that)."""
    swing = np.ptp(x, axis=0)
    x = x[:, swing > 1e-3 * swing.max()] / swing[swing > 1e-3 * swing.max()]
    middles, seconds, thirds = [], [], []
    for a, b in zip(at[:-1], at[1:]):
        own = np.flatnonzero((t >= a - 1e-9 * longest) & (t <= b + 1e-9 * longest))
        count = max(4, int(np.ceil((b - a) / (longest / 8))))
        for m in a + (np.arange(count) + .5) * (b - a) / count:
            reach = longest / 6
            while True:
                near = own[np.abs(t[own] - m) <= reach]
                apart = 1 + int((np.diff(t[near]) > longest / 100).sum()) if len(near) else 0
                if apart >= 5 or len(near) == len(own):
                    break
                reach *= 1.25
            s = (t[near] - m) / reach
            order = min(3, apart - 1)
            fit = np.zeros((4, x.shape[1]))
            if order > 0:
                fit[: order + 1] = np.linalg.lstsq(s[:, None] ** np.arange(order + 1), x[near], rcond=None)[0]
            middles.append(m), seconds.append(2 * fit[2] / reach ** 2), thirds.append(6 * fit[3] / reach ** 3)
    second, third = np.array(seconds), np.array(thirds)
    return np.array(middles), np.array([[np.sqrt((d ** 2).mean(1)) for d in (second, third)], [np.abs(d).max(1) for d in (second, third)]])


def spread(middle, second, third, at, error, start=1., blend=0.):
    """Points from 0 to the end at which every step errs by `error`."""
    points = [0.]
    mean = np.cbrt(third).mean() ** 3
    third = np.full_like(third, mean) if np.isinf(blend) else third + blend * mean
    for a, b in zip(at[:-1], at[1:]):
        own = (middle > a) & (middle < b)
        if not own.any():
            points.append(b)
            continue
        m, d2, d3 = middle[own], second[own], third[own]
        first = min(start * np.sqrt(2 * error / max(d2[0], 1e-300)), (b - a) / 4)
        want = np.minimum(np.cbrt(12 * error / np.maximum(d3, 1e-300)), b - a)
        # No step may be over GROWTH times the one before: length grows by at most (GROWTH - 1) / GROWTH a unit of time, from `first` on.
        slope = (GROWTH - 1) / GROWTH
        lengths, reach = np.empty(len(m)), first
        for k in range(len(m)):
            reach = min(reach + slope * (m[k] - (m[k - 1] if k else a)), want[k])
            lengths[k] = reach
        edges = np.concatenate([[a], .5 * (m[1:] + m[:-1]), [b]])
        count = np.concatenate([[0.], np.cumsum(np.diff(edges) / lengths)])
        done = np.interp(a + first, edges, count)
        whole = max(1, int(np.ceil(count[-1] - done - .1)))
        points += [a + first, *np.interp(done + (count[-1] - done) * np.arange(1, whole) / whole, count, edges), b]
    return np.array(points)


def everything(name):
    """The careful run of every unknown."""
    kept = f"{front.WORK}/{name}.all.npy"
    if not os.path.exists(kept):
        core = re.sub(r"^watch .*\n?", "", front.deck_of(name), flags=re.M)
        step, end, longest = front.longest_of(core)
        for m, options in front.CARES:
            with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
                out = front.go(name, core, step, end, longest * m, options, work)
            if not isinstance(out, str):
                break
        if isinstance(out, str):
            return out
        np.save(kept, out[2])
    return np.load(kept)


def one(name):
    rows, core = [], front.deck_of(name)
    step, end, longest = front.longest_of(core)
    fine, whole = front.careful(name), everything(name)
    if isinstance(whole, str) or isinstance(fine, str):
        return [{"circuit": name, "kind": front.KIND[name], "refused": f"careful: {whole if isinstance(whole, str) else fine}"}]
    at = front.corners(core, end)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        today = front.go(name, core, step, end, longest, {}, work)
        for part in (1e-9, 1e-6, 1e-4):                     # as front.py's
            base = front.go(name, core, step, end * part, end * part, {}, work)
            if not isinstance(base, str):
                break
    rows.append({"circuit": name, "kind": front.KIND[name], "grid": "today", "work": today[0] - base[0], "counts": today[1], "errors": front.errors(today[2], fine)})
    steps = today[1][0]
    middles, norms = curves(whole[:, 0], whole[:, 1:], at, longest)
    seen = set()
    for word, (second, third) in zip(("rms", "largest"), norms):
        for start in STARTS:
            for blend in BLENDS:
                if word == "largest" and np.isinf(blend):
                    continue
                for part in WIDE:
                    low, high = 1e-14, 1e2                  # the error of a step that takes part x steps points, by halving
                    for _ in range(45):
                        middle = np.sqrt(low * high)
                        if len(spread(middles, second, third, at, middle, start, blend)) - 1 > part * steps:
                            low = middle
                        else:
                            high = middle
                    points = spread(middles, second, third, at, high, start, blend)
                    if points.tobytes() in seen:
                        continue
                    seen.add(points.tobytes())
                    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
                        with open(work + "/grid", "w") as file:
                            file.write("".join(f"{p!r}\n" for p in map(float, points[1:])))
                        out = front.go(name, core, step, end, end, {"trial.grid": work + "/grid"}, work)
                    row = {"circuit": name, "kind": front.KIND[name], "grid": f"{word} start {start:g} blend {blend:g} {part}", "asked": len(points) - 1}
                    rows.append({**row, "refused": out} if isinstance(out, str) else {**row, "work": out[0] - base[0], "counts": out[1], "errors": front.errors(out[2], fine)})
    return rows


def run():
    with multiprocessing.Pool(front.JOBS) as pool, open(sys.argv[2], "a") as file:
        for rows in pool.imap_unordered(one, sys.argv[3:] or NAMES, 1):
            file.write("".join(json.dumps(r) + "\n" for r in rows))
            file.flush()
            print(rows[0]["circuit"], len(rows), [r["refused"] for r in rows if "refused" in r], flush=True)


def check():
    # By hand: x = t^3 has one third derivative, so the points are even; x = t^4 has 24 t, so a step's length goes as t^(-1/3).
    t, whole = np.linspace(0, 1, 401), np.array([0., 1.])
    middles, norms = curves(t, np.stack([t ** 3, 2 * t ** 3], 1), whole, .04)
    assert np.allclose(norms[0, 1], 6, rtol=1e-6), norms[0, 1]
    h = np.diff(spread(middles, 0 * middles, norms[0, 1], whole, 6 * .02 ** 3 / 12))[1:]
    assert len(h) > 30 and np.ptp(h[12:]) < .02 * h[-1] and abs(h[-1] - .02) < .002, h
    third = curves(t, t[:, None] ** 4, whole, .04)[1][0, 1]
    p = spread(middles, 0 * middles, third, whole, 1e-6)
    h, m = np.diff(p), .5 * (p[1:] + p[:-1])
    late = m > .5
    assert np.ptp(h[late] * np.cbrt(m[late])) < .02 * h[-1], h[late] * np.cbrt(m[late])
    # A run as the engine writes it: restarts of 1e-6 of a step behind the corner, and a last digit of 1e-9. The derivative is the wave's, not the rounding's.
    t = np.unique(np.concatenate([np.linspace(0, 1, 161), .5 + 1e-6 * 2. ** np.arange(14)]))
    x = np.where(t < .5, 0, np.sin(6 * (t - .5)))[:, None] + 1e-9 * np.random.default_rng(1).standard_normal((len(t), 1))
    middles, norms = curves(t, x, np.array([0., .5, 1.]), .1)
    behind = middles > .5
    want = 216 * np.abs(np.cos(6 * (middles[behind] - .5))) / np.ptp(x)
    assert norms[0, 1][~behind].max() < 1, norms[0, 1][~behind].max()
    assert np.abs(norms[0, 1][behind] - want).max() < .1 * want.max(), (norms[0, 1][behind] / want)
    assert .5 in spread(middles, *norms[0], np.array([0., .5, 1.]), 1e-3)
    print("the points are spread as by hand")


if __name__ == "__main__":
    {"run": run, "check": check}[sys.argv[1]]()
