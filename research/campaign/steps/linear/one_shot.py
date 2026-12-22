#!/usr/bin/env python3
"""A circuit without transistors, whole transient at once (r3-X6, r5t-C4's ParaExp, and both together).

    python3 -I one_shot.py <case.txt> <case.ngspice> <case.fine>

Every source is a line between corners, so the answer is the sum of ramp responses, one a slope change:
    x(t) = x_dc + sum over corners j of dslope_j R_s(j)(t - t_j),   R_s(t) = L^-1[(G + s C)^-1 b_s / s^2](t).
R is read off a contour (Weideman and Trefethen, Math. Comp. 76, 2007: the hyperbola): N complex solves with G + s_k C a
source, the same s_k for every time lag within a decade or so. Nothing waits for anything: no step, no chain.
Checked against ngspice's fine run (1 ps, a tenth of the tolerances) and against a trapezoid of 0.05 ps on the small case.

A contour is fitted to lags of one decade; a band of lags takes as many points as its share of the tolerance asks.

    ... <tolerance in volts> ...          prints the worst error at ngspice's own time points, and what was solved
    ... time                              (under timed.sh) one core: a complex factor, solve and the combination, against a
                                          trapezoid that factors once a step length and solves once a step

Kill line, set after the first check of its accuracy and before any time was taken: dead if it is under 2x faster than that
trapezoid on 16 cores (each part measured on one core, independent parts dealt to 16) on both line_2k and grid_2k, at an
error no worse than ngspice's.
"""
import sys
import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as spl

# Points: the worst error of a unit ramp through any single pole, over a decade of lags ending at 1; angle, step, scale.
# Fitted by Nelder-Mead over 240 poles and 25 lags.
FITTED = {4: (1.02e-3, .91619, .34315, 15.69415), 5: (4.23e-4, 1.00029, .27501, 20.30118), 6: (1.91e-4, 1.07499, .22435, 26.2597),
          7: (7.7e-5, .74981, .35761, 9.63814), 8: (2.13e-5, .79001, .31363, 11.42346), 10: (2.18e-6, .82547, .25504, 13.16511),
          12: (1.64e-7, .92573, .19915, 20.9639)}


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

    def contour(points, top):
        angle, step, scale = FITTED[points][1:]
        u = (np.arange(points) + .5) * step
        z = scale / top * (1 + np.sin(1j * u - angle))
        return z, step / np.pi * 1j * scale / top * np.cos(1j * u - angle)

    def solve(tolerance, clock=None):
        """The answer at `times`; `clock` collects the seconds of each kind of work."""
        import time
        steepest, top, answer = max(abs(d) for _, d, _ in corners), end * 1.0000001, np.tile(x_dc, (len(times), 1))
        done = {"factors": 0, "solves": 0, "factor": 0.0, "solve": 0.0, "combine": 0.0}
        while top > 1e-13:
            points = next((n for n in sorted(FITTED) if FITTED[n][0] * steepest * top <= tolerance), max(FITTED))
            need = {}
            for t, d, k in corners:
                lag = times - t
                rows = np.nonzero((lag > top / 10) & (lag <= top))[0]
                if len(rows):
                    need.setdefault(k, []).append((rows, lag[rows], d))
            top /= 10
            if not need:
                continue
            poles, weights = contour(points, top * 10)
            columns, basis = [], []
            for zk, wk in zip(poles, weights):
                t0 = time.perf_counter()
                lu = spl.splu((G + zk * C).tocsc(), permc_spec="MMD_AT_PLUS_A", options={"SymmetricMode": True}, diag_pivot_thresh=0.0)
                t1 = time.perf_counter()
                solved = lu.solve(-(Gs[:, list(need)] + zk * Cs[:, list(need)]).astype(complex))
                t2 = time.perf_counter()
                done["factors"] += 1
                done["solves"] += solved.shape[1]
                done["factor"] += t1 - t0
                done["solve"] += t2 - t1
                for column, parts in enumerate(need.values()):
                    weight = np.zeros(len(times), complex)
                    for rows, lag, d in parts:
                        weight[rows] += d * np.exp(zk * lag)
                    columns.append(weight * wk / zk ** 2)
                    basis.append(solved[:, column])
            t0 = time.perf_counter()
            W, X = np.array(columns), np.array(basis)
            answer += W.imag.T @ X.real + W.real.T @ X.imag
            done["combine"] += time.perf_counter() - t0
        return answer, done

    if sys.argv[4:] == ["time"]:
        return clock(G, C, times, theirs, want, solve, corners)
    print("  tolerance | complex factors | complex solves | in a row | worst error against the fine run")
    for tolerance in [float(v) for v in sys.argv[4:]] or (1e-2, 1e-3, 1e-4, 1e-5, 1e-6):
        answer, done = solve(tolerance)
        print(f"  {tolerance:9.0e} | {done['factors']:15d} | {done['solves']:14d} | {1:8d} | {np.abs(answer - want).max():.2e}")


def clock(G, C, times, theirs, want, solve, corners):
    import time
    steps = np.diff(np.concatenate([[0], times]))
    lengths = len({float(f"{h:.6g}") for h in steps})
    options = dict(permc_spec="MMD_AT_PLUS_A", options={"SymmetricMode": True}, diag_pivot_thresh=0.0)
    factor, one = [], []
    b = np.ones(G.shape[0])
    for _ in range(9):
        t0 = time.perf_counter()
        lu = spl.splu((G + 2e11 * C).tocsc(), **options)
        t1 = time.perf_counter()
        for _ in range(50):
            lu.solve(b)
        factor.append(t1 - t0)
        one.append((time.perf_counter() - t1) / 50)
    f, s = np.median(factor), np.median(one)
    own = np.abs(theirs - want).max()
    march = lengths * f + len(times) * s
    march16 = np.ceil(lengths / 16) * f + len(times) * s        # its factors dealt out too; its solves are a chain
    print(f"  trapezoid: {lengths} step lengths, factor {f * 1e6:.0f} us, solve {s * 1e6:.1f} us: {march * 1e3:.1f} ms on one core, {march16 * 1e3:.1f} on 16")
    for tolerance in (1e-2, 3e-3, 1e-3, 3e-4, 1e-4, 1e-5, 1e-6, 1e-7):
        runs = [solve(tolerance) for _ in range(3)]
        error = np.abs(runs[0][0] - want).max()
        if error > own:
            continue
        done = {k: np.median([r[1][k] for r in runs]) for k in runs[0][1]}
        total = done["factor"] + done["solve"] + done["combine"]
        on16 = np.ceil(done["factors"] / 16) * (done["factor"] + done["solve"]) / done["factors"] + done["combine"] / 16
        print(f"  one shot: error {error:.1e} (ngspice {own:.1e}), {done['factors']:.0f} factors {done['factor'] * 1e3:.1f} ms, {done['solves']:.0f} solves {done['solve'] * 1e3:.1f}, combination {done['combine'] * 1e3:.1f}: "
              f"{total * 1e3:.1f} ms on one core ({march / total:.2f}x), {on16 * 1e3:.2f} on 16 ({march16 / on16:.2f}x)")
        break


main()
