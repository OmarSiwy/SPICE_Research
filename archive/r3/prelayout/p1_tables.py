"""Item 1a: table / spline / Chebyshev surrogates of the bench MOSFET.  python3 -I p1_tables.py"""
import sys, time; sys.path.insert(0, '/home/claude/work/r3/prelayout')
import numpy as np, bench as B
from scipy import ndimage
from numpy.polynomial import chebyshev as Ch
LO, HI = -0.4, 1.6; I0 = 1e-9
kp, W, L = B.KPN, 1e-6, 1e-7

def model(vg, vd, vs):
    ids, g, Q, C = B.mos_eval(vg, vd, vs, kp, W, L, True)
    qi = Q[0] - B.COV * W * (2 * vg - vs - vd) - 0.1 * B.COX * W * L * vg
    return ids, g, qi

def table(n, f):
    ax = np.linspace(LO, HI, n); G = np.meshgrid(ax, ax, ax, indexing='ij')
    return ndimage.spline_filter(f(*G), order=3, mode='mirror'), (HI - LO) / (n - 1)

def bs_eval(coef, h, P):
    u = (P - LO) / h; i = np.floor(u).astype(int); t = u - i
    w = [(1 - t) ** 3 / 6, (3 * t ** 3 - 6 * t ** 2 + 4) / 6, (-3 * t ** 3 + 3 * t ** 2 + 3 * t + 1) / 6, t ** 3 / 6]
    dw = [-(1 - t) ** 2 / 2, (3 * t ** 2 - 4 * t) / 2, (-3 * t ** 2 + 2 * t + 1) / 2, t ** 2 / 2]
    val = 0.0; g = [0.0, 0.0, 0.0]
    for a in range(4):
        for b in range(4):
            for c in range(4):
                cf = coef[i[0] + a - 1, i[1] + b - 1, i[2] + c - 1]
                val = val + cf * w[a][0] * w[b][1] * w[c][2]
                g[0] = g[0] + cf * dw[a][0] * w[b][1] * w[c][2]; g[1] = g[1] + cf * w[a][0] * dw[b][1] * w[c][2]; g[2] = g[2] + cf * w[a][0] * w[b][1] * dw[c][2]
    return val, [x / h for x in g]

r = np.random.default_rng(3); P = r.uniform(-0.1, 1.3, (3, 40000))
# also a 'digital trajectory' sample: one terminal near a rail
ids, g, qi = model(*P); gm, gd = g[0], g[1]
tolI = 1e-3 * np.abs(ids) + 1e-12; tolQ = 1e-3 * np.abs(qi) + 1e-14 * 1e-3  # chgtol 1e-14 C is far above fF-scale charges; use 1e-17
print('cubic B-spline table over (vg,vd,vs), domain [%.1f,%.1f]^3; errors against reltol=1e-3, abstol=1e-12 A' % (LO, HI))
print('%5s %9s | %-34s | %-34s | %-22s | %s' % ('n', 'MB/out', 'raw Id: max e/tol  p99.9  frac>1', 'asinh Id: max e/tol  p99.9  frac>1', 'gm rel err med / max', 'QI max e/tol'))
for n in (9, 17, 33, 65, 129, 193):
    t0 = time.perf_counter()
    cI, h = table(n, lambda a, b, c: model(a, b, c)[0]); cT, _ = table(n, lambda a, b, c: np.arcsinh(model(a, b, c)[0] / I0)); cQ, _ = table(n, lambda a, b, c: model(a, b, c)[2])
    vI, gI = bs_eval(cI, h, P); vT, gT = bs_eval(cT, h, P); vQ, _ = bs_eval(cQ, h, P)
    eI = np.abs(vI - ids) / tolI; iT = I0 * np.sinh(vT); eT = np.abs(iT - ids) / tolI; gmT = I0 * np.cosh(vT) * gT[0]
    eg = np.abs(gmT - gm) / (np.abs(gm) + 1e-9); egr = np.abs(gI[0] - gm) / (np.abs(gm) + 1e-9); eQ = np.abs(vQ - qi) / tolQ
    print('%5d %9.2f | %10.3g %10.3g %8.4f     | %10.3g %10.3g %8.4f     | asinh %.1e/%.1e raw %.1e/%.1e | %.3g  (%.1fs)' % (
        n, n ** 3 * 8 / 1e6, eI.max(), np.percentile(eI, 99.9), (eI > 1).mean(), eT.max(), np.percentile(eT, 99.9), (eT > 1).mean(),
        np.median(eg), eg.max(), np.median(egr), egr.max(), eQ.max(), time.perf_counter() - t0))

print('\n1-D piecewise Chebyshev fit of the univariate kernel F(x)=softplus(x)^2 on [-40,40] (replaces exp+log1p+mul):')
f = lambda x: B.softplus(x)[0] ** 2
for width in (2.0, 1.0, 0.5, 0.25):
    for deg in (5, 7, 9, 11):
        edges = np.arange(-40, 40 + 1e-9, width); worst = 0.0
        for a, b in zip(edges[:-1], edges[1:]):
            p = Ch.Chebyshev.interpolate(f, deg, domain=[a, b]); xx = np.linspace(a, b, 101); worst = max(worst, np.max(np.abs(p(xx) - f(xx)) / f(xx)))
        print('  width %.2f deg %2d: segments %4d, table %6.1f kB, bytes gathered/eval %3d, max rel err %.1e' % (width, deg, len(edges) - 1, (len(edges) - 1) * (deg + 1) * 8 / 1e3, (deg + 1) * 8, worst))
