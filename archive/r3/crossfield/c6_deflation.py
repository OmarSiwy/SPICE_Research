"""C6: deflated Newton (Farrell, Birkisson, Funke) for multiple DC operating points, as a wrapper that changes only
the LENGTH of the ordinary Newton step. With m(x) = prod_i (|x - r_i|^-2 + 1) over the roots r_i already found and
dn = -J^-1 F the plain Newton step, the Newton step for m(x) F(x) = 0 is  d = dn / (1 - (grad m . dn) / m):
same Jacobian, same factor, same device evaluation; one dot product extra. Every root reported is checked against the
UNDEFLATED residual. Completeness is not guaranteed.
Circuit: K independent resistor-loaded cross-coupled NMOS latches (shared example's MOS model), 2K unknowns, 3^K roots.
Run: python3 -I c6_deflation.py
"""
import sys, os, itertools
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from shared import mos, P0
VDD, R = 5.0, 4e3
def FJ(x):
    Kl = len(x) // 2; F = np.empty_like(x); J = np.zeros((len(x), len(x)))
    for l in range(Kl):
        a, b = 2 * l, 2 * l + 1
        for me, other in ((a, b), (b, a)):
            ID, gm, gds = mos(np.array([x[other]]), np.array([x[me]]), P0)
            F[me] = (x[me] - VDD) / R + ID[0]; J[me, me] = 1 / R + gds[0]; J[me, other] = gm[0]
    return F, J
def newton(x0, roots, maxit=200, lim=1.0, p=2.0):
    x = x0.copy()
    for it in range(1, maxit + 1):
        F, J = FJ(x); dn = np.linalg.solve(J, -F)
        if roots:
            dlog = np.zeros_like(x)                          # grad m / m = sum_i grad m_i / m_i
            for r in roots:
                e = x - r; n2 = e @ e; mi = n2 ** (-p / 2) + 1; dlog += (-p * e * n2 ** (-p / 2 - 1)) / mi
            den = 1 - dlog @ dn; d = dn / den
        else: d = dn
        nrm = np.max(np.abs(d))
        if nrm > lim: d *= lim / nrm
        x = x + d
        if np.max(np.abs(d)) < 1e-11 and np.max(np.abs(FJ(x)[0])) < 1e-12: return x, it
    return None, maxit
for Kl, lim, p in ((1, 1.0, 2.0), (1, 5.0, 2.0), (1, 5.0, 1.0), (2, 1.0, 2.0), (2, 5.0, 2.0), (2, 5.0, 1.0), (3, 5.0, 2.0), (3, 5.0, 1.0)):
    n = 2 * Kl; x0 = np.full(n, 2.5) + 0.3 * np.arange(n) / n          # one fixed, slightly asymmetric starting point
    roots, its, fails = [], [], 0
    for attempt in range(3 ** Kl + 4):
        x, it = newton(x0, roots, lim=lim, p=p)
        if x is None: fails += 1; its.append(it); break
        assert all(np.max(np.abs(x - r)) > 1e-6 for r in roots); roots.append(x); its.append(it)
    # brute-force reference: plain Newton from a grid of starts
    ref = []
    for st in itertools.product((0.2, 1.2, 4.5), repeat=n):
        x, it = newton(np.array(st), [])
        if x is not None and all(np.max(np.abs(x - r)) > 1e-6 for r in ref): ref.append(x)
    print(f'K={Kl} latches ({n} unknowns), step cap {lim} V, deflation power {p}: reference finds {len(ref)} roots (expected {3 ** Kl}); deflation from ONE start finds {len(roots)} '
          f'with Newton iterations per root {its[:len(roots)]}' + (f', then stops after a failed run of {its[-1]} iterations' if fails else ''))
    if Kl == 1 and len(roots) == 3: print('      roots (v1, v2):', [tuple(float(v) for v in np.round(r, 4)) for r in roots], ' max |F| undeflated:', float(max(np.max(np.abs(FJ(r)[0])) for r in roots)))
x, it = newton(np.full(2, 2.5) + 0.3 * np.arange(2) / 2, []); print(f'plain Newton from the same start: 1 root in {it} iterations; it can never report the others')
