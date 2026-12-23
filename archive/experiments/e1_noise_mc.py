"""E1: (A) adjoint integrated / sampled noise; (B) adjoint control-variate Monte Carlo + shared-factor ensemble chord.
Run: python3 -I e1_noise_mc.py
"""
import sys, time
sys.path.insert(0, '/home/claude/work/experiments')
import numpy as np
from shared import *

rng = np.random.default_rng(1)
x0, _ = dc_newton(1.0, P0)
f, q, G, C, aux = evaluate(x0, 1.0, P0)
G0, C0m = G[0], C[0]
print('OP', x0[0])

# ---------------- (A1) LTI: Parseval adjoint vs AC sweep ----------------
fourkT = 4 * KB * TEMP
def sources(aux, p, i=0):
    e = np.eye(4)
    return [('RD', fourkT / p['RD'], e[0]), ('RE', fourkT / p['RE'], e[1]), ('RL', fourkT / p['RL'], e[2]),
            ('Rs(L1)', fourkT * p['Rs'], e[3]), ('M1 ch', fourkT * p['gamma'] * aux['gm'][i], e[0]),
            ('Q1 shot c', 2 * QE * abs(aux['IC'][i]), e[1]), ('Q1 shot b', 2 * QE * abs(aux['IB'][i]), e[0] - e[1])]
src = sources(aux, P0)
l = np.array([0, 0, 1.0, 0])
B = np.array([b for _, _, b in src]).T          # 4 x K
S = np.array([s for _, s, _ in src])

# AC reference: adjoint solve per frequency, trapezoid on a log grid
def ac_integrated(npd):
    fr = np.logspace(0, 9, 9 * npd + 1)
    H2 = np.empty((len(fr), len(S)))
    for i, fq_ in enumerate(fr):
        z = np.linalg.solve((G0 + 2j * np.pi * fq_ * C0m).T, l)
        H2[i] = np.abs(B.T @ z) ** 2
    z0 = np.linalg.solve(G0.T, l)
    low = np.abs(B.T @ z0) ** 2 * fr[0]
    return S * (low + np.trapezoid(H2, fr, axis=0)), len(fr)
ac_ref, nf_ref = ac_integrated(400)
print('\n(A1) LTI integrated output noise, per source, V^2')
for npd in (10, 30, 100):
    v, nf = ac_integrated(npd)
    print(f'  AC sweep {nf:5d} freq pts: total {v.sum():.6e}  rel.err vs {nf_ref}-pt ref {abs(v.sum()-ac_ref.sum())/ac_ref.sum():.2e}')

def parseval_adjoint(h, T_end):
    # C^T z' + G^T z = 0, C^T z(0+) = l ; trapezoidal
    Ct, Gt = C0m.T, G0.T
    z = np.zeros(4)
    z[2] = 1 / Ct[2, 2]; z[3] = 0.0
    z[:2] = np.linalg.solve(Gt[:2, :2], -Gt[:2, 2:] @ z[2:])     # consistent algebraic part
    A = Ct * (2 / h) + Gt
    R = Ct * (2 / h) - Gt
    Ainv = np.linalg.inv(A)
    n = int(round(T_end / h))
    acc = np.zeros(len(S)); hk = B.T @ z; acc += 0.5 * hk ** 2
    for _ in range(n):
        z = Ainv @ (R @ z)
        hk = B.T @ z
        acc += hk ** 2
    acc -= 0.5 * hk ** 2
    return S / 2 * acc * h, n
for h in (2e-6, 5e-7, 1e-7):
    v, n = parseval_adjoint(h, 7e-4)
    print(f'  Parseval adjoint transient h={h:.0e} ({n} solves, 1 factor): total {v.sum():.6e} rel.err {abs(v.sum()-ac_ref.sum())/ac_ref.sum():.2e}')
v, n = parseval_adjoint(1e-7, 7e-4)
print('  per-source  (AC ref | adjoint transient | rel diff):')
for (name, _, _), a, b in zip(src, ac_ref, v):
    print(f'    {name:10s} {a:.5e} {b:.5e} {abs(a-b)/a:.1e}')
print(f'  total rms noise {np.sqrt(ac_ref.sum())*1e6:.4f} uV (AC) vs {np.sqrt(v.sum())*1e6:.4f} uV (adjoint)')

# ---------------- (A2) LTV: sampled noise at one instant on a large-signal trajectory ----------------
h = 5e-7; Tper = 1e-4; nsteps = 600; A_tone = 0.2
x = x0.copy(); f_, q_, Gn, Cn, auxn = evaluate(x, 1.0, P0)
Clist = [Cn[0].copy()]; Glist = [Gn[0].copy()]; Slist = [np.array([s for _, s, _ in sources(auxn, P0)])]
newton_total = 0
for n in range(1, nsteps + 1):
    t = n * h; u = 1.0 + A_tone * np.cos(2 * np.pi * t / Tper) - A_tone   # starts at 1.0, swings 0.6..1.0
    qold = q_.copy(); xn = x.copy()
    for it in range(50):
        f_, q_, Gn, Cn, auxn = evaluate(xn, u, P0)
        r = (q_ - qold) / h + f_
        dx = np.linalg.solve(Cn / h + Gn, -r[..., None])[..., 0]
        dvbe = dx[:, 0] - dx[:, 1]; s = min(1.0, 0.1 / max(abs(dvbe[0]), 1e-30))
        xn = xn + s * dx; newton_total += 1
        if np.max(np.abs(dx)) < 1e-11: break
    x = xn; f_, q_, Gn, Cn, auxn = evaluate(x, u, P0)
    Clist.append(Cn[0].copy()); Glist.append(Gn[0].copy()); Slist.append(np.array([s for _, s, _ in sources(auxn, P0)]))
print(f'\n(A2) LTV sampled noise at t={nsteps*h*1e6:.0f} us on tone A=0.2 trajectory ({nsteps} BE steps, {newton_total} Newton its); ve range check last x={x[0]}')
# backward discrete adjoint: one transposed solve per step
lam = np.linalg.solve((Clist[nsteps] / h + Glist[nsteps]).T, l)
contrib = np.zeros(len(S))
for n in range(nsteps, 0, -1):
    contrib += (B.T @ lam) ** 2 * Slist[n] / (2 * h)
    if n > 1:
        lam = np.linalg.solve((Clist[n - 1] / h + Glist[n - 1]).T, Clist[n - 1].T @ lam / h)
var_adj = contrib.sum()
# reference 1: forward full covariance recursion (N^2 state)
Pm = np.zeros((4, 4))
for n in range(1, nsteps + 1):
    Ainv = np.linalg.inv(Clist[n] / h + Glist[n])
    Phi = Ainv @ Clist[n - 1] / h
    Q = Ainv @ B @ np.diag(Slist[n] / (2 * h)) @ B.T @ Ainv.T
    Pm = Phi @ Pm @ Phi.T + Q
var_cov = l @ Pm @ l
# reference 2: noise Monte Carlo lanes on the same LTV recursion
for Mmc in (200, 2000, 20000):
    xl = np.zeros((Mmc, 4))
    for n in range(1, nsteps + 1):
        Ainv = np.linalg.inv(Clist[n] / h + Glist[n])
        w = rng.standard_normal((Mmc, len(S))) * np.sqrt(Slist[n] / (2 * h))
        xl = (xl @ (Clist[n - 1].T / h) + w @ B.T) @ Ainv.T
    print(f'  noise MC {Mmc:6d} lanes x {nsteps} steps: sigma {np.sqrt(xl[:,2].var())*1e6:.4f} uV  (sampling s.e. ~{100/np.sqrt(2*Mmc):.1f}%)')
print(f'  adjoint (1 fwd + 1 backward sweep): sigma {np.sqrt(var_adj)*1e6:.4f} uV ; full covariance recursion: {np.sqrt(var_cov)*1e6:.4f} uV ; rel diff {abs(var_adj-var_cov)/var_cov:.1e}')
print('  per-source share at this instant:', {name: f'{c/var_adj*100:.1f}%' for (name, _, _), c in zip(src, contrib)})

# ---------------- (B) Monte Carlo: control variate + shared-factor chord ----------------
print('\n(B) Monte Carlo on DC vo')
names = ['vth', 'k', 'bf', 'RD', 'RE', 'RL']
sig = np.array([0.01, 0.02 * 2e-3, 10.0, 40.0, 10.0, 10.0])
Jinv = np.linalg.inv(G0)
sens = np.zeros(len(names)); dxdp = np.zeros((len(names), 4))
for j, nme in enumerate(names):
    d = 1e-6 * abs(P0[nme])
    pp = dict(P0); pp[nme] = P0[nme] + d; pm = dict(P0); pm[nme] = P0[nme] - d
    dfdp = (evaluate(x0, 1.0, pp)[0][0] - evaluate(x0, 1.0, pm)[0][0]) / (2 * d)
    dxdp[j] = -Jinv @ dfdp; sens[j] = dxdp[j, 2]
print('  sensitivities dvo/dp:', dict(zip(names, np.round(sens, 9))))
sig_lin = np.sqrt(np.sum((sens * sig) ** 2)); print(f'  linear sigma = {sig_lin*1e3:.3f} mV')

Mtot = 20000
dP = rng.standard_normal((Mtot, len(names))) * sig
p = dict(P0)
for j, nme in enumerate(names): p[nme] = P0[nme] + dP[:, j]
def conv_mask(dx, x, reltol, vabs, iabs):
    tol = reltol * np.abs(x) + np.array([vabs, vabs, vabs, iabs])
    return np.all(np.abs(dx) <= tol, axis=1)
def run(mode, reltol, vabs, iabs, maxit=60):
    x = np.tile(x0, (Mtot, 1)); its = np.zeros(Mtot, int); active = np.ones(Mtot, bool)
    for it in range(maxit):
        f, q, G, C, aux = evaluate(x, 1.0, p)
        dx = -(f @ Jinv.T) if mode == 'chord' else np.linalg.solve(G, -f[..., None])[..., 0]
        dx[~active] = 0
        x = x + dx; its[active] += 1
        done = conv_mask(dx, x, reltol, vabs, iabs)
        active &= ~done
        if not active.any(): break
    return x, its, active.sum()
xt, its_t, nf = run('newton', 1e-12, 1e-13, 1e-16)
y = xt[:, 2]
for mode in ('newton', 'chord'):
    for (rt, va, ia, lab) in ((1e-3, 1e-6, 1e-12, 'SPICE tol'), (1e-9, 1e-12, 1e-15, 'tight')):
        xs, its, nfail = run(mode, rt, va, ia)
        err = np.abs(xs[:, 2] - y)
        print(f'  {mode:6s} {lab:9s}: iterations mean {its.mean():.2f} max {its.max()} (std {its.std():.2f}), not converged {nfail}; '
              f'|vo error| vs converged: median {np.median(err):.1e} max {err.max():.1e} V')
ylin = x0[0, 2] + dP @ sens
e = y - ylin
print(f'  MC ({Mtot}): mean {y.mean():.6f} V, sigma {y.std(ddof=1)*1e3:.3f} mV; nominal {x0[0,2]:.6f}')
print(f'  corr(y, y_lin) = {np.corrcoef(y, ylin)[0,1]:.5f}; std of residual e=y-y_lin: {e.std(ddof=1)*1e3:.3f} mV; mean shift E[e] = {e.mean()*1e3:.3f} mV')
print(f'  variance-reduction factor for the mean: Var(y)/Var(e) = {y.var()/e.var():.1f}x fewer samples for the same s.e.')
# sigma estimator: plain vs control-variate, spread over batches
for nb in (100, 400):
    Bn = Mtot // nb
    yb = y[:Bn * nb].reshape(Bn, nb); eb = e[:Bn * nb].reshape(Bn, nb); lb = ylin[:Bn * nb].reshape(Bn, nb)
    s_plain = yb.std(axis=1, ddof=1)
    # CV: Var(y) = sig_lin^2 (exact) + Var(e) + 2 Cov(ylin, e)
    cov = ((lb - x0[0, 2]) * (eb - eb.mean(axis=1, keepdims=True))).sum(axis=1) / (nb - 1)
    s_cv = np.sqrt(np.maximum(sig_lin ** 2 + eb.var(axis=1, ddof=1) + 2 * cov, 0))
    print(f'  sigma estimate from batches of {nb}: plain {s_plain.mean()*1e3:.3f} +- {s_plain.std()*1e3:.3f} mV ; control-variate {s_cv.mean()*1e3:.3f} +- {s_cv.std()*1e3:.3f} mV '
          f'-> {(s_plain.std()/s_cv.std())**2:.1f}x fewer samples')
# tail probability with linear-model mean-shift importance sampling
spec = x0[0, 2] - 3.0 * sig_lin
p_plain = (y < spec).mean()
shift = -3.0 * (sens * sig ** 2) / sig_lin          # most probable failure point of the linear model
def tail_is(Mis, seed):
    r = np.random.default_rng(seed)
    dPi = r.standard_normal((Mis, len(names))) * sig + shift
    pi = dict(P0)
    for j, nme in enumerate(names): pi[nme] = P0[nme] + dPi[:, j]
    xi = np.tile(x0, (Mis, 1)) + dPi @ dxdp
    for it in range(40):
        f, q, G, C, aux = evaluate(xi, 1.0, pi)
        dx = np.linalg.solve(G, -f[..., None])[..., 0]
        xi = xi + dx
        if np.max(np.abs(dx)) < 1e-12: break
    logw = -(dPi @ (shift / sig ** 2)) + 0.5 * np.sum(shift ** 2 / sig ** 2)
    return np.mean(np.exp(logw) * (xi[:, 2] < spec))
est = np.array([tail_is(500, s) for s in range(40)])
pt = est.mean()
print(f'  tail P(vo < nominal-3 sigma_lin): plain MC over {Mtot}: {p_plain:.3e}; IS with 500 samples: {pt:.3e} +- {est.std():.1e} (run-to-run)')
print(f'  plain-MC s.e. at 500 samples would be {np.sqrt(pt*(1-pt)/500):.1e} -> IS needs ~{(pt*(1-pt)/500)/est.var():.0f}x fewer samples')
