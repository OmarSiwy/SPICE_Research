"""How many roots of a pencil lie within a small circle, by its determinant in 60 digits: who is right where double precision is not enough.
Use: exact.py <pencil> <centre> <radius> ...   needs numpy and scipy. Oracle: the winding of the determinant about nought."""
import sys, math, numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sl
from decimal import Decimal as D, getcontext
import pencils
getcontext().prec = 60
POINTS = 64

def angle(A, B, order, z):
    """The angle of `det(A + z B)`, its rows and columns taken in `order`, but for the order's own sign, the same at every z."""
    n = len(order); at = np.empty(n, int); at[order] = range(n); zr, zi = D(z[0]), D(z[1])
    rows = [dict() for _ in range(n)]
    for M, r, i in ((A.tocoo(), D(1), D(0)), (B.tocoo(), zr, zi)):
        for p, q, v in zip(M.row, M.col, M.data):
            v = D(float(v)); p, q = at[p], at[q]; x = rows[p].get(q, (D(0), D(0))); rows[p][q] = (x[0] + v * r, x[1] + v * i)
    below = [set() for _ in range(n)]
    for p, row in enumerate(rows):
        for q in row:
            if q < p: below[q].add(p)
    total = 0.
    for k in range(n):
        a, b = rows[k][k]; size = a * a + b * b; total += math.atan2(float(b / size.sqrt()), float(a / size.sqrt()))
        right = [(q, v) for q, v in rows[k].items() if q > k]
        for p in below[k]:
            c, d = rows[p].pop(k); fr, fi = (c * a + d * b) / size, (d * a - c * b) / size
            for q, (e, f) in right:
                x = rows[p].get(q)
                if x is None:
                    x = (D(0), D(0))
                    if q < p: below[q].add(p)
                rows[p][q] = (x[0] - fr * e + fi * f, x[1] - fr * f - fi * e)
    return total

A, B = pencils.load(sys.argv[1])[0]; big, _ = pencils.blocks(A, B); A, B = max(big, key=lambda t: t[0].shape[0])
order = sl.splu((A + 1e3 * B).tocsc(), permc_spec="MMD_AT_PLUS_A", options={"SymmetricMode": True}).perm_c.argsort()
for centre, radius in zip(sys.argv[2::2], sys.argv[3::2]):
    turns = [angle(A, B, order, (D(centre) + D(radius) * D(math.cos(t)), D(radius) * D(math.sin(t)))) for t in 2 * np.pi * np.arange(POINTS) / POINTS]
    steps = np.remainder(np.diff(turns + turns[:1]) + np.pi, 2 * np.pi) - np.pi
    print(f"{centre} within {radius}: {steps.sum() / 2 / np.pi:.3f} (largest step {abs(steps).max():.2f})", flush=True)
