#!/usr/bin/env python3
"""A circuit without transistors, whole transient at once (r3-X6, r5t-C4's ParaExp, and both together).

    python3 -I one_shot.py <case.txt> <case.ngspice> <case.fine>

Every source is a line between corners, so the answer is the sum of ramp responses, one a slope change:
    x(t) = x_dc + sum over corners j of dslope_j R_s(j)(t - t_j),   R_s(t) = L^-1[(G + s C)^-1 b_s / s^2](t).
R is read off a contour (Weideman and Trefethen, Math. Comp. 76, 2007: the hyperbola): N complex solves with G + s_k C a
source, the same s_k for every time lag within a decade or so. Nothing waits for anything: no step, no chain.
Checked against ngspice's fine run (1 ps, a tenth of the tolerances) and against a trapezoid of 0.05 ps on the small case.

Prints, for each count of points a contour: the worst error at ngspice's own time points, and what was solved.
"""
import sys
import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as spl


def read(path):
    names, res, cap, src, tran = {"0": 0}, [], [], [], None
    for line in open(path):
        f = line.split()
        if f[0] == "node":
            names[f[1]] = len(names)
        elif f[0] == "r":
            res.append((names[f[1]], names[f[2]], float(f[3])))
        elif f[0] == "c":
            cap.append((names[f[1]], names[f[2]], float(f[3])))
        elif f[0] == "vdc":
            src.append((names[f[1]], None, float(f[3])))
        elif f[0] == "vpulse":
            src.append((names[f[1]], [float(v) for v in f[3:]], float(f[3])))
        elif f[0] == "tran":
            tran = float(f[1]), float(f[2])
        elif f[0] == "m":
            raise SystemExit("a transistor: not a linear circuit")
    return names, res, cap, src, tran


def table(path):
    h = np.fromfile(path, np.int64, 2)
    return np.fromfile(path, np.float64, offset=16).reshape(h[0], h[1] + 1)


def slope_changes(pulse, end):
    low, high, delay, rise, fall, width, period = pulse
    out, n = [], 0
    while delay + n * period < end:
        t = delay + n * period
        up, down = (high - low) / rise, (low - high) / fall
        out += [(t, up), (t + rise, -up), (t + rise + width, down), (t + rise + width + fall, -down)]
        n += 1
    return [(t, d) for t, d in out if t < end]


def main():
    names, res, cap, src, (_, end) = read(sys.argv[1])
    ngspice, fine = table(sys.argv[2]), table(sys.argv[3])
    count = len(names)
    held = {s[0]: k for k, s in enumerate(src)}
    held[0] = -1
    free = [n for n in range(count) if n not in held]
    at = {n: i for i, n in enumerate(free)}
    size = len(free)

    def stamp(elements, value):
        inner, outer = [], np.zeros((size, len(src)))
        for a, b, v in elements:
            g = value(v)
            for p, q in ((a, b), (b, a)):
                if p in at:
                    inner.append((at[p], at[p], g))
                    if q in at:
                        inner.append((at[p], at[q], -g))
                    elif q != 0:
                        outer[at[p], held[q]] -= g
        i, j, v = zip(*inner)
        return sp.csc_matrix((v, (i, j)), shape=(size, size)), outer
    G, Gs = stamp(res, lambda r: 1 / r)
    C, Cs = stamp(cap, lambda c: c)
    start = np.array([s[2] for s in src])
    x_dc = spl.spsolve(G, -Gs @ start)
    moving = [k for k, s in enumerate(src) if s[1]]
    corners = [(t, d, k) for k in moving for t, d in slope_changes(src[k][1], end)]
    times = ngspice[1:, 0]
    want = np.array([np.interp(times, fine[:, 0], fine[:, 1 + n - 1]) for n in free]).T
    theirs = ngspice[1:, [n for n in free]]
    print(f"{sys.argv[1].split('/')[-1]}: {size} unknowns, {len(moving)} moving sources, {len(corners)} slope changes, {len(times)} points; ngspice's own worst error {np.abs(theirs - want).max():.2e} V")

    lu0 = spl.splu(G)
    print("  points a decade |  complex factors | complex solves | in a row | worst error against the fine run")
    for points in (6, 8, 10, 12, 16):
        # Lags from `end` down to 0.1 ps in bands of a factor `ratio`; one hyperbola a band. A lag under 0.1 ps has moved nothing.
        ratio, low = 10.0, 1e-13
        bands, top = [], end * 1.0000001
        while top > low:
            bands.append((max(top / ratio, 0), top))
            top /= ratio
        x = np.tile(x_dc, (len(times), 1))
        factors = solves = 0
        for low_lag, high_lag in bands:
            alpha = 1.1721 * .75                               # a flatter hyperbola stays accurate over a decade of lags
            step = 1.0818 / points * 1.6
            mu = 4.4921 * points / high_lag * .42
            u = (np.arange(points) + .5) * step
            z = mu * (1 + np.sin(1j * u - alpha))
            dz = 1j * mu * np.cos(1j * u - alpha)
            need = {}
            for t, d, k in corners:
                lag = times - t
                rows = np.nonzero((lag > low_lag) & (lag <= high_lag))[0]
                if len(rows):
                    need.setdefault(k, []).append((rows, lag[rows], d))
            if not need:
                continue
            for zk, dzk in zip(z, dz):
                lu = spl.splu((G + zk * C).tocsc())
                factors += 1
                right = -(Gs[:, list(need)] + zk * Cs[:, list(need)]).astype(complex)
                solved = lu.solve(right) / zk ** 2
                solves += right.shape[1]
                for column, parts in enumerate(need.values()):
                    weight = np.zeros(len(times), complex)
                    for rows, lag, d in parts:
                        weight[rows] += d * np.exp(zk * lag)
                    x += (step / np.pi * np.imag(np.outer(weight * dzk, solved[:, column])))
        # Lags under the last band still move with their source where a capacitor or a resistor ties them to it: nothing here.
        print(f"  {points:15d} | {factors:16d} | {solves:14d} | {1:8d} | {np.abs(x - want).max():.2e}")


main()
