"""C2: sampling and control-variate upgrades to round 2's B4 on the same DC ensemble (shared example, 6 parameters).
 (a) scrambled Sobol (randomised QMC) against iid sampling, for each quantity B4 averages: variance of the estimator
     over R independent scrambles at N = 2^m lanes, against sigma^2/N.
 (b) a regression surrogate fitted on K pilot lanes (quadratic / cubic in the 6 standardised parameters) used ONLY as
     (i) a control variate whose mean is known in closed form, (ii) the Newton / chord initial guess.
 (c) the B4 telescope rebuilt on top: level l = l chord iterations (nominal factor) STARTED FROM THE SURROGATE.
 (d) a 96-dimensional embedding of the same problem: plain Sobol order against one Householder rotation that puts the
     adjoint gradient direction on Sobol dimension 1.
Run: python3 -I c2_qmc_cv.py
"""
import sys, os, time, itertools
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from scipy.stats import qmc, norm
from shared import P0, evaluate, dc_newton
t0 = time.time()
names = ['vth', 'k', 'bf', 'RD', 'RE', 'RL']
sig = np.array([10e-3, 0.02 * P0['k'], 0.10 * P0['bf'], 0.01 * P0['RD'], 0.01 * P0['RE'], 0.01 * P0['RL']])
x0, _ = dc_newton(1.0, P0); f0, _, G0, _, _ = evaluate(x0, 1.0, P0); Jinv = np.linalg.inv(G0[0]); y0 = x0[0, 2]
S = np.zeros((4, 6))                                   # state sensitivities per unit standard deviation (adjoint-equivalent)
for j, nm in enumerate(names):
    d = 1e-6 * abs(P0[nm]); pp = dict(P0); pm = dict(P0); pp[nm] += d; pm[nm] -= d
    S[:, j] = (-Jinv @ ((evaluate(x0, 1.0, pp)[0][0] - evaluate(x0, 1.0, pm)[0][0]) / (2 * d))) * sig[j]
def params(Z):
    p = {k: (np.full(len(Z), v) if k in names else v) for k, v in P0.items()}
    for j, nm in enumerate(names): p[nm] = p[nm] + Z[:, j] * sig[j]
    return p
def newton(Z, xs, tol_abs=1e-12, spice=False, chord=False, maxit=30):
    p = params(Z); x = xs.copy(); its = np.zeros(len(Z), int); act = np.ones(len(Z), bool)
    for it in range(maxit):
        f, _, G, _, _ = evaluate(x, 1.0, p); dx = -(f @ Jinv.T) if chord else np.linalg.solve(G, -f[..., None])[..., 0]
        x[act] += dx[act]; its[act] += 1
        if spice: act &= ~np.all(np.abs(dx) <= 1e-3 * np.abs(x) + 1e-6 * np.array([1, 1, 1, 1e-3]), axis=1)
        else: act &= np.max(np.abs(dx), axis=1) > tol_abs
        if not act.any(): break
    return x, its
def chord_levels(Z, xs, L=3):
    p = params(Z); x = xs.copy(); out = []
    for l in range(L):
        f = evaluate(x, 1.0, p)[0]; x = x - f @ Jinv.T; out.append(x[:, 2].copy())
    return out
def feats(Z, deg):
    cols = [np.ones(len(Z))] + [Z[:, i] for i in range(6)] + [Z[:, i] * Z[:, j] for i, j in itertools.combinations_with_replacement(range(6), 2)]
    if deg == 3: cols += [Z[:, i] * Z[:, j] * Z[:, k] for i, j, k in itertools.combinations_with_replacement(range(6), 3)]
    return np.stack(cols, axis=1)
def feat_mean(deg):                                    # E[feature] under N(0, I): closed form (odd moments vanish)
    m = [1.0] + [0.0] * 6 + [1.0 if i == j else 0.0 for i, j in itertools.combinations_with_replacement(range(6), 2)]
    if deg == 3: m += [0.0] * len(list(itertools.combinations_with_replacement(range(6), 3)))
    return np.array(m)

rng = np.random.default_rng(1); M = 20000; Z = rng.standard_normal((M, 6)); X0 = np.tile(x0, (M, 1))
xinf, itsN = newton(Z, X0); y = xinf[:, 2]; ylin = y0 + Z @ S[2]; ch = chord_levels(Z, X0); sd = y.std(ddof=1)
print(f'iid reference, M={M}: std(y) {sd*1e3:.2f} mV; Newton its from nominal {itsN.mean():.2f}; std(y-ylin) {np.std(y-ylin)*1e3:.3f} mV; std(y1-ylin) {np.std(ch[0]-ylin)*1e3:.3f} mV; std(y2-y1) {np.std(ch[1]-ch[0])*1e3:.4f} mV')
thr = y.mean() - 2 * sd
funcs = {'y': lambda r: r['y'], 'y - ylin': lambda r: r['y'] - r['ylin'], 'y1 - ylin (B4 level 1)': lambda r: r['c'][0] - r['ylin'], 'y2 - y1 (B4 level 2)': lambda r: r['c'][1] - r['c'][0],
         '(y-y0)^2 - (ylin-y0)^2': lambda r: (r['y'] - y0) ** 2 - (r['ylin'] - y0) ** 2, '1[y < mean - 2 sigma]': lambda r: (r['y'] < thr).astype(float)}
def run(Zs):
    X = np.tile(x0, (len(Zs), 1)); xi, _ = newton(Zs, X); return dict(y=xi[:, 2], ylin=y0 + Zs @ S[2], c=chord_levels(Zs, X, 2))
ref = run(Z); var_iid = {k: f(ref).var(ddof=1) for k, f in funcs.items()}
print('\n(a) scrambled Sobol against iid: variance-reduction factor  (sigma^2/N) / Var_over_scrambles[mean_N],  R = 24 scrambles')
ms = (6, 8, 10, 12); R = 24; tab = {k: [] for k in funcs}
for m in ms:
    est = {k: [] for k in funcs}
    for r in range(R):
        Zs = norm.ppf(np.clip(qmc.Sobol(6, scramble=True, seed=1000 * m + r).random_base2(m), 1e-12, 1 - 1e-12)); res = run(Zs)
        for k, f in funcs.items(): est[k].append(f(res).mean())
    for k in funcs: tab[k].append((var_iid[k] / 2 ** m) / np.var(est[k], ddof=1))
print(f'    {"quantity":28s}' + ''.join(f'{"N=" + str(2**m):>10s}' for m in ms) + '   fitted rate Var ~ N^-a')
for k in funcs:
    a = 1 + np.polyfit(np.log(2.0 ** np.array(ms)), np.log(tab[k]), 1)[0]
    print(f'    {k:28s}' + ''.join(f'{v:10.1f}' for v in tab[k]) + f'   a = {a:.2f}')

print('\n(b) regression surrogate from K pilot lanes: control variate (mean known in closed form) and initial guess')
Zp_all = np.random.default_rng(2).standard_normal((500, 6)); xp_all, _ = newton(Zp_all, np.tile(x0, (500, 1)))
print(f'    {"surrogate":26s} {"std(y - s) mV":>14s} {"var ratio vs ylin":>18s} {"Newton its 1e-12":>17s} {"Newton its, SPICE tol":>22s} {"chord its, SPICE tol":>21s}')
def itrow(nm, xs, resid):
    _, a = newton(Z, xs); _, b = newton(Z, xs, spice=True); _, c = newton(Z, xs, spice=True, chord=True)
    print(f'    {nm:26s} {np.std(resid)*1e3:14.4f} {np.var(y-ylin)/max(np.var(resid),1e-300):18.1f} {a.mean():17.2f} {b.mean():22.2f} {c.mean():21.2f}')
itrow('nominal point', X0, y - y0); itrow('linear (adjoint) model', x0 + Z @ S.T, y - ylin)
sur = {}
for K, deg in ((56, 2), (100, 2), (200, 2), (500, 2), (200, 3), (500, 3)):
    Fp = feats(Zp_all[:K], deg); coef = np.linalg.lstsq(Fp, xp_all[:K], rcond=None)[0]; Xs = feats(Z, deg) @ coef
    sur[(K, deg)] = coef; itrow(f'degree {deg}, K={K} ({Fp.shape[1]} terms)', Xs, y - Xs[:, 2])

print('\n(c) B4 telescope with the surrogate as control variate and as the chord starting point (cost x eps^2 for the mean, units of one pass)')
def mlmc(V, C): return float(np.sum(np.sqrt(np.array(V) * np.array(C))) ** 2)
V = [np.var(ch[0] - ylin), np.var(ch[1] - ch[0]), np.var(ch[2] - ch[1])]; base = mlmc(V, [1, 2, 3]); plain = y.var() * itsN.mean()
print(f'    plain MC, per-lane Newton: {plain:.3e}   B4 as in round 2 (3 levels): {base:.3e} ({plain/base:.0f}x)   floor of that control variate: {V[0]:.3e}')
for (K, deg) in ((56, 2), (200, 2), (500, 3)):
    coef = sur[(K, deg)]; Xs = feats(Z, deg) @ coef; s = Xs[:, 2]; c2 = chord_levels(Z, Xs, 3)
    V2 = [np.var(c2[0] - s), np.var(c2[1] - c2[0]), np.var(c2[2] - c2[1])]; c = mlmc(V2, [1, 2, 3]); bias = abs((y - c2[2]).mean())
    pilot = K * itsN.mean()
    print(f'    surrogate degree {deg}, K={K}: level std {np.sqrt(V2[0])*1e3:.4f} mV, {np.sqrt(V2[1])*1e6:.3f} uV, {np.sqrt(V2[2])*1e9:.3f} nV -> {c:.3e} ({base/c:.0f}x under B4, {plain/c:.0f}x under plain); bias left {bias:.1e} V; pilot {pilot:.0f} passes, repaid once eps < {np.sqrt((base - c) / pilot)*1e6:.1f} uV')
# RQMC on the new level 1
coef = sur[(200, 2)]; est = []
for r in range(R):
    Zs = norm.ppf(np.clip(qmc.Sobol(6, scramble=True, seed=77000 + r).random_base2(10), 1e-12, 1 - 1e-12)); Xs = feats(Zs, 2) @ coef
    est.append((chord_levels(Zs, Xs, 1)[0] - Xs[:, 2]).mean())
Xs = feats(Z, 2) @ coef; v1 = np.var(chord_levels(Z, Xs, 1)[0] - Xs[:, 2])
print(f'    RQMC on that level 1 (K=200, degree 2), N=1024: variance-reduction factor {v1 / 1024 / np.var(est, ddof=1):.1f} (the residual is rough: third order and up)')

print('\n(d) same problem embedded in 96 dimensions (each parameter = weighted sum of 16 independent normals), N = 1024, R = 24')
d = 96; Wt = np.random.default_rng(5).standard_normal((6, 16)); Wt /= np.linalg.norm(Wt, axis=1, keepdims=True)
B = np.zeros((6, d));
for j in range(6): B[j, 16 * j:16 * (j + 1)] = Wt[j]
g = B.T @ S[2]; u = g / np.linalg.norm(g); e1 = np.zeros(d); e1[0] = 1; hv = e1 - u; H = np.eye(d) - 2 * np.outer(hv, hv) / (hv @ hv)   # H e1 = u
Q6 = np.linalg.qr(np.c_[B.T, np.random.default_rng(6).standard_normal((d, d - 6))])[0]                                  # first 6 columns span the 6 parameter directions
for lab, T in (('plain Sobol order', np.eye(d)), ('adjoint gradient on dimension 1 (one Householder)', H), ('6 parameter directions on dimensions 1-6', Q6)):
    est = {'y': [], 'y - ylin': []}
    for r in range(R):
        Zd = norm.ppf(np.clip(qmc.Sobol(d, scramble=True, seed=5000 + r).random_base2(10), 1e-12, 1 - 1e-12)) @ T.T; res = run(Zd @ B.T)
        est['y'].append(res['y'].mean()); est['y - ylin'].append((res['y'] - res['ylin']).mean())
    print(f'    {lab:52s} VRF for mean(y): {var_iid["y"] / 1024 / np.var(est["y"], ddof=1):8.1f}   for mean(y - ylin): {var_iid["y - ylin"] / 1024 / np.var(est["y - ylin"], ddof=1):6.1f}')
print(f'[{time.time() - t0:.1f} s]')
