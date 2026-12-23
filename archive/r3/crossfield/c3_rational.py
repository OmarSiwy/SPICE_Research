"""C3: a rational 'one-shot' step against time stepping and Krylov exponentials on a linear(ised) window.
x(h) = exp(-h C^-1 G) x0.  Rational form: exp(z) ~ r_inf + sum_k c_k / (z - p_k)  (AAA fit on the negative real axis)
  =>  x(h) ~ r_inf x0 - sum_k c_k (h G + p_k C)^-1 C x0 : K independent complex-shifted solves (K/2 by conjugate symmetry),
  the kernel shape of AC lanes and of round 2's B6, with NO outer iteration and no time-step error.
Case A: one supply rail of rails.py (symmetric, definite: the error is bounded by max |r - exp| on the negative axis).
Case B: the full linearised 12x12 deck (non-symmetric: no bound; measured).
Counts: linear solves, sequential depth in solves, error against an exact reference.   Run: python3 -I c3_rational.py
"""
import sys, os, time, warnings
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla, scipy.linalg as la
from scipy.interpolate import AAA
from rails import build
t0 = time.time()
def fit(deg):
    """poles from AAA on a Mobius-mapped Chebyshev grid of (-inf, 0]; residues by least squares on the samples
    (scipy's residues() of this fit are only accurate to 1e-3: measured), poles on the negative axis dropped."""
    t = np.cos(np.pi * (np.arange(3000) + 0.5) / 3000); zm = 9 * (t - 1) / (t + 1)
    with warnings.catch_warnings():
        warnings.simplefilter('ignore'); r = AAA(zm, np.exp(zm), rtol=0, max_terms=deg + 1)
    p = r.poles(); p = p[~((np.abs(p.imag) < 1e-8 * np.abs(p)) & (p.real <= 0))]
    zs = np.unique(np.r_[0.0, -np.logspace(-10, 10, 3000), zm]); M = np.c_[1.0 / (zs[:, None] - p[None, :]), np.ones(len(zs))]
    sol = np.linalg.lstsq(M, np.exp(zs).astype(complex), rcond=None)[0]; return p, sol[:-1], sol[-1]
print('rational fit of exp(z) on (-inf, 0] (AAA poles, least-squares residues):')
fits = {}
for deg in (8, 10, 14):
    p, c, rinf = fit(deg); zz = np.r_[0.0, -np.logspace(-12, 12, 20001)]; err = np.max(np.abs(rinf + (c[None, :] / (zz[:, None] - p[None, :])).sum(axis=1) - np.exp(zz)))
    fits[deg] = (p, c, rinf, err)
    print(f'  {len(p)} poles ({int((p.imag > 0).sum())} conjugate pairs): max |r - exp| on (-inf, 0] = {err:.1e}, |r(inf)| = {abs(rinf):.1e}, '
          f'distance of the poles from the negative axis >= {np.min(np.where(p.real < 0, np.abs(p.imag), np.abs(p))):.2f}, largest |residue| = {np.abs(c).max():.1f}')

def rat_apply(G, C, h, x0, p, c, rinf):
    out = rinf * x0.astype(complex); b = C @ x0; ns = 0
    for pk, ck in zip(p, c):
        if pk.imag < -1e-14 * abs(pk): continue
        y = sla.splu(sp.csc_matrix(h * G + pk * C)).solve(b.astype(complex)); ns += 1
        out -= ck * y if abs(pk.imag) <= 1e-14 * abs(pk) else 2 * (ck * y).real
    return out.real, ns
def stepper(G, C, h, x0, N, kind):
    dt = h / N; x = x0.copy()
    if kind == 'trap':
        lu = sla.splu(sp.csc_matrix(C / dt + G / 2)); R = (C / dt - G / 2).tocsr()
        for _ in range(N): x = lu.solve(R @ x)
        return x, N
    g = 2 - np.sqrt(2); lu = sla.splu(sp.csc_matrix(C + (g * dt / 2) * G))       # TR-BDF2: both stages share one matrix
    for _ in range(N):
        xg = lu.solve((C - (g * dt / 2) * G) @ x); x = lu.solve(C @ (xg / (g * (2 - g)) - x * (1 - g) ** 2 / (g * (2 - g))))
    return x, 2 * N
def si_krylov(G, C, h, x0, m, gam):
    """shift-invert Arnoldi on B = (C + gam h G)^-1 C  (A = -C^-1 G, B = (I - gam h A)^-1); exp(hA) = f(B), f(mu) = exp((1 - 1/mu)/gam)"""
    lu = sla.splu(sp.csc_matrix(C + gam * h * G)); n = len(x0); V = np.zeros((m + 1, n)); H = np.zeros((m + 1, m)); beta = np.linalg.norm(x0); V[0] = x0 / beta
    for j in range(m):
        w = lu.solve(C @ V[j])
        for i in range(j + 1): H[i, j] = V[i] @ w; w -= H[i, j] * V[i]
        H[j + 1, j] = np.linalg.norm(w)
        if H[j + 1, j] < 1e-14: m = j + 1; break
        V[j + 1] = w / H[j + 1, j]
    Hm = H[:m, :m]; F = la.expm((np.eye(m) - np.linalg.inv(Hm)) / gam); return beta * (V[:m].T @ F[:, 0])

def study(name, G, C, exact, hs, x0):
    print(f'\n{name}')
    for lab, h in hs:
        xe = exact(h); nrm = np.linalg.norm(xe); line = f'  h = {lab}: |x(h)|/|x0| = {nrm / np.linalg.norm(x0):.2e}\n'
        for tol in (8, 10, 14):
            p, c, rinf, err = fits[tol]; xr, ns = rat_apply(G, C, h, x0, p, c, rinf)
            line += f'     rational, {len(p):2d} poles: {ns:2d} complex solves in parallel (depth 1), error/|x0| = {np.linalg.norm(xr - xe) / np.linalg.norm(x0):.1e}  (scalar bound {err:.1e})\n'
        for kind in ('trap', 'trbdf2'):
            res = []
            for target in (1e-4, 1e-7):
                N = 1
                while N <= 16384:
                    x, s = stepper(G, C, h, x0, N, kind)
                    if np.linalg.norm(x - xe) / np.linalg.norm(x0) < target: break
                    N *= 2
                res.append(f'{s} sequential solves for {target:.0e}' if N <= 16384 else f'>{s} for {target:.0e}')
            line += f'     {kind:7s} uniform steps: ' + '; '.join(res) + '\n'
        res = []
        for target in (1e-4, 1e-7):
            for m in range(2, 81, 2):
                if np.linalg.norm(si_krylov(G, C, h, x0, m, 0.1) - xe) / np.linalg.norm(x0) < target: break
            res.append(f'{m} sequential solves for {target:.0e}' if m < 80 else f'>80 for {target:.0e}')
        line += f'     shift-invert Krylov (gamma = 0.1): ' + '; '.join(res)
        print(line)

# ---- case A: one rail, symmetric definite pencil ----
A1, P1, isG = build(40, 40, alpha=1.0); A0, P0_, _ = build(40, 40, alpha=0.0); iG = np.where(isG)[0]
Gm = sp.csr_matrix(P0_[iG][:, iG]); Cm = sp.csr_matrix(P1[iG][:, iG]) - Gm
nc, lab = sp.csgraph.connected_components(Gm); i1 = np.where(lab == 0)[0]; G = sp.csc_matrix(Gm[i1][:, i1]); C = sp.csc_matrix(Cm[i1][:, i1])
lam, V = la.eigh(G.toarray(), C.toarray()); x0 = np.random.default_rng(3).standard_normal(len(i1))
exactA = lambda h: V @ (np.exp(-h * lam) * (V.T @ (C @ x0)))
print(f'\ncase A: rail of 40x40, n={len(i1)}; rates {lam[0]:.2e} .. {lam[-1]:.2e} 1/s (stiffness {lam[-1]/lam[0]:.1e}); slow time constant tau = {1/lam[0]:.2e} s')
study('case A (symmetric): random initial state', G, C, exactA, [('0.01 tau', 0.01 / lam[0]), ('0.3 tau', 0.3 / lam[0]), ('3 tau', 3 / lam[0])], x0)
# ---- case B: full linearised deck, non-symmetric ----
Af1, _, _ = build(12, 12, alpha=1.0); Af0, _, _ = build(12, 12, alpha=0.0); Gf = sp.csc_matrix(Af0); Cf = sp.csc_matrix(Af1 - Af0); nB = Gf.shape[0]
Md = np.linalg.solve(Cf.toarray(), Gf.toarray()); ev = np.linalg.eigvals(Md); x0b = np.random.default_rng(4).standard_normal(nB)
print(f'\ncase B: full 12x12 deck, n={nB}: eigenvalues of C^-1 G: Re in [{ev.real.min():.2e}, {ev.real.max():.2e}], max |Im/Re| = {np.max(np.abs(ev.imag) / np.abs(ev.real)):.2e}, '
      f'cond(eigenvectors) = {np.linalg.cond(np.linalg.eig(Md)[1]):.1e}')
slow = np.abs(ev.real).min()
study('case B (non-symmetric): random initial state', Gf, Cf, lambda h: la.expm(-h * Md) @ x0b, [('0.01/|slowest rate|', 0.01 / slow), ('0.3/|slowest rate|', 0.3 / slow)], x0b)
print(f'[{time.time() - t0:.1f} s]')
