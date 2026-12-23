#!/usr/bin/env python3
"""y2_tt_rb.py -- lead 2: tensor trains and reduced bases across parameters.  Run: python3 -I y2_tt_rb.py
A. The 6-parameter, 20,000-lane mismatch ensemble of rounds 1-2 (shared example, DC, output vo):
   state-snapshot singular values; functional tensor train of vo on a 7^6 Gauss-Hermite grid (TT-SVD of the full tensor,
   so ranks are the best a cross method could find); cut-HDMR of order 1 and 2; each as a control variate on the 20,000 lanes.
B. 400 mismatch parameters: round-3 bench ota_cascade(40) (120 unknowns, 200 MOSFETs; a threshold shift and a gain factor per device).
   snapshot singular values; reduced-basis Galerkin solve with a residual certificate; chord levels (B4); variances as control variates.
C. 5 global corner parameters on the same circuit: snapshot decay, reduced-basis start against nominal start (Newton iterations).
"""
import sys, os, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import numpy as np
from shared import P0, evaluate, dc_newton
import bench as B

t00 = time.process_time()
# ------------------------------------------------------------------ A
names = ['vth', 'k', 'bf', 'RD', 'RE', 'RL']
sig = np.array([10e-3, 0.02 * P0['k'], 0.10 * P0['bf'], 0.01 * P0['RD'], 0.01 * P0['RE'], 0.01 * P0['RL']])
x0, _ = dc_newton(1.0, P0); y0 = x0[0, 2]


def solve_lanes(xi):
    M = xi.shape[0]; p = {k: (np.full(M, v) if k in names else v) for k, v in P0.items()}
    for j, nm in enumerate(names): p[nm] = p[nm] + xi[:, j] * sig[j]
    x = np.tile(x0, (M, 1))
    for it in range(40):
        f, _, G, _, _ = evaluate(x, 1.0, p); dx = np.linalg.solve(G, -f[..., None])[..., 0]; x += dx
        if np.abs(dx).max() < 1e-12: break
    return x


rng = np.random.default_rng(1); M = 20000; XI = rng.standard_normal((M, 6)); Xmc = solve_lanes(XI); ymc = Xmc[:, 2]
s = np.linalg.svd(Xmc - x0, compute_uv=False)
print(f'A. 6 parameters, {M} lanes. std(vo) = {ymc.std(ddof=1)*1e3:.2f} mV. State snapshots (20000 x 4): singular values / first = {np.round(s/s[0], 6).tolist()}  (the state has 4 unknowns: a reduced basis is vacuous here)')
n = 7; nodes, wts = np.polynomial.hermite_e.hermegauss(n); wts = wts / wts.sum(); d = 6
grid = np.stack(np.meshgrid(*([nodes] * d), indexing='ij'), -1).reshape(-1, d)
T = (solve_lanes(grid)[:, 2] - y0).reshape([n] * d)
lag = np.stack([np.prod([(XI - nodes[m]) / (nodes[j] - nodes[m]) for m in range(n) if m != j], axis=0) for j in range(n)], -1)   # (M, d, n)


def tt_svd(T, r):
    cores = []; C = T.reshape(1, -1); rk = 1
    for k in range(d - 1):
        C = C.reshape(rk * n, -1); U, s_, Vt = np.linalg.svd(C, full_matrices=False); rr = min(r, len(s_))
        cores.append(U[:, :rr].reshape(rk, n, rr)); C = s_[:rr, None] * Vt[:rr]; rk = rr
    cores.append(C.reshape(rk, n, 1)); return cores


def tt_eval(cores):
    v = np.ones((M, 1))
    for k, c in enumerate(cores): v = np.einsum('la,anb,ln->lb', v, c, lag[:, k, :])
    return v[:, 0]


def tt_mean(cores):
    v = np.ones((1,))
    for c in cores: v = np.einsum('a,anb,n->b', v, c, wts)
    return v[0]


sens = np.zeros(6)
f0, _, G0, _, _ = evaluate(x0, 1.0, P0); Jinv = np.linalg.inv(G0[0])
for j, nm in enumerate(names):
    dd = 1e-6 * abs(P0[nm]); pp = dict(P0); pm = dict(P0); pp[nm] += dd; pm[nm] -= dd
    sens[j] = (-Jinv @ ((evaluate(x0, 1.0, pp)[0][0] - evaluate(x0, 1.0, pm)[0][0]) / (2 * dd)))[2] * sig[j]
lin = XI @ sens; e_lin = (ymc - y0 - lin).std(ddof=1)
c3 = (n - 1) // 2; idx0 = [c3] * d
g1 = [T[tuple(idx0[:i] + [slice(None)] + idx0[i + 1:])] for i in range(d)]
h1 = sum(np.einsum('ln,n->l', lag[:, i, :], g1[i]) for i in range(d)); h2 = h1.copy()
for i in range(d):
    for j in range(i + 1, d):
        sl = list(idx0); sl[i] = slice(None); sl[j] = slice(None); g2 = T[tuple(sl)] - g1[i][:, None] - g1[j][None, :]
        h2 += np.einsum('ln,nm,lm->l', lag[:, i, :], g2, lag[:, j, :])
full = np.einsum('abcdef,la,lb,lc,ld,le,lf->l', T, *[lag[:, k, :] for k in range(d)], optimize=True)
print(f'   surrogate of vo on a {n}^6 = {n**d} Gauss-Hermite grid; residual std on the 20,000 lanes; solves a method needs at least')
print(f'     {"linear sensitivities (B4 level-1 control variate)":58s} residual {e_lin*1e3:8.4f} mV   solves: 1 adjoint')
print(f'     {"cut-HDMR order 1 (additive)":58s} residual {(ymc-y0-h1).std(ddof=1)*1e3:8.4f} mV   solves: {1+d*(n-1)}')
print(f'     {"cut-HDMR order 2 (pairs)":58s} residual {(ymc-y0-h2).std(ddof=1)*1e3:8.4f} mV   solves: {1+d*(n-1)+d*(d-1)//2*(n-1)**2}')
nrmT = np.linalg.norm(T)
for r in (1, 2, 3, 4, 6, 8):
    cs = tt_svd(T, r); rec = np.einsum('anb,bmc,cod,dpe,eqf,frg->nmopqr', *cs); npar = sum(c.size for c in cs)
    print(f'     {f"tensor train, rank {r} (TT-SVD of the full tensor)":58s} residual {(ymc-y0-tt_eval(cs)).std(ddof=1)*1e3:8.4f} mV   '
          f'TT parameters {npar:5d} (a cross method needs a small multiple);  grid error {np.linalg.norm(rec-T)/nrmT:.1e};  mean by quadrature {tt_mean(cs)*1e3:+.4f} mV')
print(f'     {"full grid interpolant (no rank cut)":58s} residual {(ymc-y0-full).std(ddof=1)*1e3:8.4f} mV   solves: {n**d}')
print(f'     reference: mean(vo - vo_nominal) by 20,000 lanes with the full-grid control variate = {((ymc-y0-full).mean() + np.einsum("abcdef,a,b,c,d,e,f->", T, *([wts]*d)))*1e3:+.4f} mV '
      f'+- {(ymc-y0-full).std(ddof=1)/np.sqrt(M)*1e3:.5f};  round 3 (X5): quadratic K=56 0.59 mV, cubic K=500 0.10 mV')
tA = time.process_time() - t00

# ------------------------------------------------------------------ B, C: bench circuit with per-device parameters
c = B.ota_cascade(40); N, Md = c.N, c.M; kp0 = c.kp.copy(); c._dvt = np.zeros(Md); _devv = c.devv
def devv(x, vk):
    vf, vg, vd, vs = _devv(x, vk); return vf, vg - c._dvt, vd, vs
c.devv = devv
vk0 = c.vk(0.0); xn = B.robust_op(c); yi = N - 1


def setp(dvt, dbeta, dvdd=0.0):
    c._dvt = dvt; c.kp = kp0 * (1 + dbeta); vk = vk0.copy(); vk[1] *= (1 + dvdd); return vk


def newton(x, vk, spice=False, itmax=60):
    x = x.copy()
    for k in range(1, itmax + 1):
        F, _, Gd, _ = c.ev(x, vk, True); dx = -c.lu(Gd).solve(F); x += np.clip(dx, -0.3, 0.3)
        if (np.all(np.abs(dx) <= 1e-3 * np.abs(x) + 1e-6) if spice else np.abs(dx).max() < 1e-11): return x, k
    return x, itmax


def rb(V, vk, xs=None):
    a = np.zeros(V.shape[1]); x = xn.copy() if xs is None else xs.copy()
    for k in range(1, 40):
        F, _, Gd, _ = c.ev(x, vk, True); G = c.mat(Gd)
        da = np.linalg.solve(V.T @ (G @ V), -(V.T @ F)); a += da; x = x + V @ da
        if np.abs(V @ da).max() < 1e-10: break
    return x, k, np.abs(c.ev(x, vk, False)[0]).max()


vk = setp(np.zeros(Md), np.zeros(Md)); xn, _ = newton(xn, vk); F0, _, Gd0, _ = c.ev(xn, vk, True); lu0 = c.lu(Gd0); G0s = c.mat(Gd0)
lam = np.zeros(c.NK); e = np.zeros(N); e[yi] = 1.0; lam[:N] = B.spla.splu(G0s.T.tocsc()).solve(e)
vf, vg, vd, vs = c.devv(xn, vk); ids, g, _, _ = c.raw(vg, vd, vs, True); wgt = c.typ * (lam[c.Td] - lam[c.Ts])
sens_vt = -(-g[0]) * wgt; sens_b = -(ids) * wgt          # dy/d(dvt_i), dy/d(dbeta_i)
rng = np.random.default_rng(7); K = 500; s_vt, s_b = 5e-3, 0.02
DV = rng.standard_normal((K, Md)) * s_vt; DB = rng.standard_normal((K, Md)) * s_b
X = np.zeros((K, N)); its = np.zeros(K); CH = np.zeros((K, 5, N))
for l in range(K):
    vk = setp(DV[l], DB[l]); X[l], its[l] = newton(xn, vk); x = xn.copy()
    for j in range(5):
        x = x - lu0.solve(c.ev(x, vk, False)[0]); CH[l, j] = x
y = X[:, yi]; ylin = xn[yi] + DV @ sens_vt + DB @ sens_b
sv = np.linalg.svd(X - xn, compute_uv=False); sv /= sv[0]
print(f'\nB. ota_cascade(40): {N} unknowns, {Md} MOSFETs, {2*Md} mismatch parameters (sigma_VT {s_vt*1e3:.0f} mV, sigma_beta {s_b*100:.0f}%), {K} lanes; std(y) = {y.std(ddof=1)*1e3:.2f} mV; Newton its per lane {its.mean():.2f}')
print(f'   snapshot matrix ({K} x {N}): modes with singular value above 1e-2 / 1e-4 / 1e-6 of the first: {int((sv>1e-2).sum())} / {int((sv>1e-4).sum())} / {int((sv>1e-6).sum())} of {N}')
ntr = 200; Ub, _, _ = np.linalg.svd((X[:ntr] - xn).T, full_matrices=False); te = np.arange(ntr, K)
print(f'   predictors on {len(te)} test lanes (basis from the first {ntr} lanes): rms error of y, max state error, variance of (y - predictor) / variance of y, cost')
def rowp(lab, yp, xerr, cost): print(f'     {lab:44s} rms err y {np.sqrt(np.mean((y[te]-yp)**2))*1e6:10.3f} uV   max |dx| {xerr*1e6:10.2f} uV   var ratio {np.var(y[te]-yp)/np.var(y[te]):.2e}   {cost}')
rowp('adjoint-linear model (closed-form mean)', ylin[te], np.nan, '1 adjoint solve in all')
for j in range(4): rowp(f'chord level {j+1} (nominal factor)', CH[te, j, yi], np.abs(CH[te, j] - X[te]).max(), f'{j+1} residual pass + solve per lane')
for r in (10, 20, 40, 80, 120):
    V = Ub[:, :r]; yp = np.zeros(len(te)); xe = 0.0; kk = 0; res = 0.0; y1 = np.zeros(len(te)); xe1 = 0.0
    for q, l in enumerate(te):
        vk = setp(DV[l], DB[l]); xr, k, rs = rb(V, vk); yp[q] = xr[yi]; xe = max(xe, np.abs(xr - X[l]).max()); kk += k; res = max(res, rs)
        x1 = xr - lu0.solve(c.ev(xr, vk, False)[0]); y1[q] = x1[yi]; xe1 = max(xe1, np.abs(x1 - X[l]).max())
    rowp(f'reduced basis r={r} (Galerkin)', yp, xe, f'{kk/len(te):.1f} full Jacobian passes per lane, no sparse solve; certificate max|F| {res:.1e} A')
    if r in (20, 80): rowp(f'   + one chord correction', y1, xe1, 'one more residual pass + solve')
D = [CH[:, 0, yi] - ylin] + [CH[:, j, yi] - CH[:, j - 1, yi] for j in range(1, 5)]; Vl = np.array([dd.var(ddof=1) for dd in D]); Cl = np.arange(1, 6.0)
b4 = float(np.sum(np.sqrt(Vl[:4] * Cl[:4])) ** 2); mc = y.var(ddof=1) * its.mean()
print(f'   B4 telescope at {2*Md} parameters: level std (uV) {np.round(np.sqrt(Vl)*1e6, 3).tolist()}; cost x eps^2 = {b4:.3e} against plain Monte Carlo {mc:.3e} -> {mc/b4:.0f}x fewer passes; bias left after 4 levels {abs((y-CH[:,3,yi]).mean())*1e6:.3f} uV')
tB = time.process_time() - t00 - tA

# ------------------------------------------------------------------ C: corners
isn = c.typ > 0; rng = np.random.default_rng(11); Kc = 150; box = np.array([0.03, 0.03, 0.10, 0.10, 0.10])
TH = rng.uniform(-1, 1, (Kc, 5)) * box
def corner(th): return setp(np.where(isn, th[0], th[1]), np.where(isn, th[2], th[3]), th[4])
Xc = np.zeros((Kc, N)); itn = np.zeros(Kc); its_s = np.zeros(Kc)
for l in range(Kc):
    vk = corner(TH[l]); Xc[l], itn[l] = newton(xn, vk); _, its_s[l] = newton(xn, vk, spice=True)
svc = np.linalg.svd(Xc - xn, compute_uv=False); svc /= svc[0]
print(f'\nC. 5 corner parameters (VTn, VTp +-30 mV; beta_n, beta_p, VDD +-10%), {Kc} random corners: max |x - x_nominal| = {np.abs(Xc-xn).max():.3f} V')
print(f'   snapshot modes above 1e-2 / 1e-4 / 1e-6: {int((svc>1e-2).sum())} / {int((svc>1e-4).sum())} / {int((svc>1e-6).sum())} of {N};   Newton from the nominal point: {its_s.mean():.2f} its to SPICE tolerance, {itn.mean():.2f} to 1e-11')
Sfd = np.zeros((5, N))
for j in range(5):
    th = np.zeros(5); th[j] = 0.1 * box[j]; Sfd[j] = (newton(xn, corner(th))[0] - newton(xn, corner(-th))[0]) / (2 * th[j])
for ntr_c in (8, 16, 32):
    Uc, _, _ = np.linalg.svd((Xc[:ntr_c] - xn).T, full_matrices=False); tc = np.arange(32, Kc)
    for r in sorted({min(5, ntr_c), min(10, ntr_c), min(20, ntr_c)}):
        V = Uc[:, :r]; er = []; k1 = []; k2 = []; kr = []
        for l in tc:
            vk = corner(TH[l]); xr, k, rs = rb(V, vk); er.append(np.abs(xr - Xc[l]).max()); kr.append(k)
            k1.append(newton(xr, vk, spice=True)[1]); k2.append(newton(xr, vk)[1])
        print(f'   reduced basis from {ntr_c:2d} corners, r={r:2d}: max state error median {np.median(er)*1e3:8.4f} mV, worst {np.max(er)*1e3:8.3f} mV; reduced its {np.mean(kr):.1f}; '
              f'then full Newton {np.mean(k1):.2f} its (SPICE tol), {np.mean(k2):.2f} (1e-11)')
kl = [newton(xn + TH[l] @ Sfd, corner(TH[l]), spice=True)[1] for l in range(32, Kc)]; el = [np.abs(xn + TH[l] @ Sfd - Xc[l]).max() for l in range(32, Kc)]
print(f'   linear predictor (5 sensitivity solves): max state error median {np.median(el)*1e3:.4f} mV, worst {np.max(el)*1e3:.3f} mV; then full Newton {np.mean(kl):.2f} its (SPICE tol)')
print(f'cpu: A {tA:.1f} s, B {tB:.1f} s, C {time.process_time()-t00-tA-tB:.1f} s')
