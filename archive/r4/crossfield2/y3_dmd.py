#!/usr/bin/env python3
"""y3_dmd.py -- lead 3: can a decomposition learned from a short transient start steady-state solvers close to the answer?
Run: python3 -I y3_dmd.py        (circuits and solvers are round 3's, imported from copies of s3_periodic.py and s2_envelope.py)
(a) driven diode ladder, shooting-Newton (trapezoid, 200 steps per period, matrix-free GMRES on I - M):
    start from zero | after m transient periods | after m periods + extrapolation of the stroboscopic snapshots
    (reduced-rank extrapolation, and a rank-truncated DMD of the same snapshots; in exact arithmetic the same Krylov object).
    Work unit: one period sweep (nonlinear transient period = 1; one GMRES matrix-vector product = 1).
(b) Van der Pol LC oscillator (autonomous), strong and weak pump: shooting with unknown period started from
    the last transient cycle | Aitken (linear DMD of the cycle amplitudes) | Koopman observable a^-2 (affine fit).
(c) warped envelope (WaMPDE) of the tuned VCO: Newton iterations per slow step with no predictor, a linear predictor,
    and a rank-1 DMD predictor on the slow axis.
"""
import sys, os, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import numpy as np
import s3_periodic as S3
import s2_envelope as S2

t0 = time.process_time()


def period(ck, x0, Tp, want_M):
    h = 1 / (ck.f0 * Tp); N = ck.N; cI = 2 * ck.c / h * np.eye(N)
    x = x0.copy(); f, q, G = ck.ev(x[None], np.array([0.0])); fprev = f[0]; Ms = []
    for n in range(1, Tp + 1):
        t = np.array([n * h]); xn = x.copy()
        for it in range(50):
            f, q, G1 = ck.ev(xn[None], t); F = 2 * ck.c * (xn - x) / h + f[0] + fprev
            dx = np.linalg.solve(cI + G1[0], -F); sc = min(1.0, 0.3 / max(np.abs(dx).max(), 1e-30)); xn = xn + sc * dx
            if np.abs(dx).max() < 1e-11: break
        f1, q, G1 = ck.ev(xn[None], t)
        if want_M:
            f0_, q0, G0 = ck.ev(x[None], t); Ms.append((np.linalg.inv(cI + G1[0]), cI - G0[0]))
        x = xn; fprev = f1[0]
    return x, Ms


def shoot(ck, x0, Tp, tol=1e-9):
    N = ck.N; work = 0; its = 0; x0 = x0.copy(); mu = None
    for sh in range(40):
        xT, Ms = period(ck, x0, Tp, True); r = xT - x0; work += 1
        if np.abs(r).max() < tol: break
        def mv(v):
            for Ai, Bm in Ms: v = Ai @ (Bm @ v)
            return v
        dxg, g, ok = S3.gmres(lambda v: v - mv(v), r, None, 1e-6, N + 2); work += g; its += 1
        x0 = x0 + dxg
    M = np.eye(N)
    for Ai, Bm in Ms: M = Ai @ (Bm @ M)
    return x0, its, work, np.sort(np.abs(np.linalg.eigvals(M)))[::-1]


def rre(X):
    U = np.diff(X, axis=0).T; W = np.diff(U, axis=1)
    xi = -np.linalg.lstsq(W, U[:, 0], rcond=1e-12)[0]; return X[0] + U[:, :-1] @ xi


def dmd_fp(X, rtol=1e-8):
    U = np.diff(X, axis=0).T; Q, s, _ = np.linalg.svd(U[:, :-1], full_matrices=False); r = int((s > rtol * s[0]).sum()); Q = Q[:, :r]
    A = (Q.T @ U[:, 1:]) @ np.linalg.pinv(Q.T @ U[:, :-1]); ul = Q.T @ U[:, -1]
    return X[-1] + Q @ np.linalg.solve(np.eye(r) - A, A @ ul), r, np.sort(np.abs(np.linalg.eigvals(A)))[::-1][:3]


print('== (a) driven diode ladder: shooting-Newton iterations and total work in period sweeps')
for N, A in ((12, 2.0), (24, 1.0), (48, 1.0)):
    ck = S3.Ladder(N, A); Tp = 200
    xs, k0, w0, mu = shoot(ck, np.zeros(N), Tp)
    slow = np.log(1e-6) / np.log(mu[0])
    print(f'  N={N} A={A}: largest Floquet multipliers {np.round(mu[:3], 4).tolist()} -> plain transient needs ~{slow:.0f} periods for 1e-6;  cold shooting: {k0} Newton its, {w0} sweeps')
    X = [np.zeros(N)]
    for m in range(1, 17):
        X.append(period(ck, X[-1], Tp, False)[0])
        if m in (4, 8, 16):
            Xa = np.array(X); e_m = np.abs(Xa[-1] - xs).max(); xr = rre(Xa); xd, r, ev = dmd_fp(Xa)
            _, k1, w1, _ = shoot(ck, Xa[-1], Tp); _, k2, w2, _ = shoot(ck, xr, Tp); _, k3, w3, _ = shoot(ck, xd, Tp)
            print(f'     m={m:2d} periods: error of x_m {e_m:.2e} V | RRE {np.abs(xr-xs).max():.2e} | DMD(rank {r}) {np.abs(xd-xs).max():.2e} (|RRE-DMD| {np.abs(xr-xd).max():.1e}; DMD eigenvalues {np.round(ev, 3).tolist()})'
                  f' | then shooting its / total sweeps: from x_m {k1} / {m+w1};  from RRE {k2} / {m+w2};  from DMD {k3} / {m+w3};  cold {k0} / {w0}')
ta = time.process_time() - t0

print('\n== (b) Van der Pol LC oscillator: shooting with unknown period, Newton iterations from each start')
for GA, lab in ((2e-3, 'strong pump (settles in ~3 cycles)'), (1.1e-3, 'weak pump (envelope time constant 2 ms = 32 cycles)')):
    S3.GA = GA; a_true = np.sqrt(4 * (GA - S3.GV) / (3 * S3.G3)); Tlin = 2 * np.pi * np.sqrt(S3.LV * S3.CV)
    itr, Tr, vr = S3.shoot_osc(a_true, Tlin, 200)
    def rhs(v, il): return -(il + (S3.GV - GA) * v + S3.G3 * v**3) / S3.CV, v / S3.LV
    h = Tlin / 400; v, il = 0.05, 0.0; t = 0.0; ak = []; tk = []
    while len(ak) < 25:
        a1, b1 = rhs(v, il); a2, b2 = rhs(v + h / 2 * a1, il + h / 2 * b1); a3, b3 = rhs(v + h / 2 * a2, il + h / 2 * b2); a4, b4 = rhs(v + h * a3, il + h * b3)
        v1 = v + h / 6 * (a1 + 2 * a2 + 2 * a3 + a4); il1 = il + h / 6 * (b1 + 2 * b2 + 2 * b3 + b4)
        if il < 0 <= il1:
            s = -il / (il1 - il); ak.append(v + s * (v1 - v)); tk.append(t + s * h)
        t += h; v, il = v1, il1
    ak = np.array(ak); Tk = np.diff(tk)
    print(f'  {lab}: converged orbit v0 = {vr:.5f} V, T = {Tr*1e6:.4f} us (from the analytic guess: {itr} its)')
    for m in (6, 12, 24):
        a = ak[:m + 1]; Tm = Tk[m - 1]
        ait = a[-1] - (a[-1] - a[-2]) ** 2 / (a[-1] - 2 * a[-2] + a[-3])
        g = a ** -2.0; lamc = np.polyfit(g[:-1], g[1:], 1); gs = lamc[1] / (1 - lamc[0]); koop = gs ** -0.5 if gs > 0 else np.nan
        row = []
        for nm, st in (('last cycle', a[-1]), ('Aitken / linear DMD', ait), ('Koopman a^-2', koop)):
            if not np.isfinite(st) or st <= 0: row.append(f'{nm}: start invalid ({st:.3g})'); continue
            k, T_, v_ = S3.shoot_osc(st, Tm, 200); ok = np.isfinite(T_) and abs(v_ - vr) < 1e-6
            row.append(f'{nm}: a={st:.4f} (err {abs(st-vr)/vr*100:5.1f}%) -> {k if ok else "FAIL"} its')
        print(f'     after {m:2d} cycles: ' + ' | '.join(row))
    k, T_, v_ = S3.shoot_osc(0.2, Tlin, 200); print(f'     blind start a=0.2 V, linear-LC period: {k if np.isfinite(T_) and abs(v_-vr)<1e-6 else "FAIL"} its')
S3.GA = 2e-3
tb = time.process_time() - t0 - ta


def wampde_pred(K, H1, pred):
    """round-3 wampde(mode='warp') with a start predictor on the slow axis; returns total Newton iterations and per-step mean after step 2."""
    S = 2 * K + 1; tau = 2 * np.pi * np.arange(S) / S; Dh = S2.dmat(S); nsl = int(round(S2.TEND / H1)); LV = S2.LV
    X = np.stack([0.3 * np.cos(tau), 0.3 / (1e5 * LV) * np.sin(tau)], axis=1); w = 1e5; hist = []; sol = []; newton = 0; per = []; amp = []
    for m in range(0, nsl + 1):
        t1 = m * H1; c, cd = S2.cap(t1); Cm = np.diag([c, LV])
        if m == 0: a0, qh = 0.0, 0.0
        elif m == 1: a0, qh = 1.0 / H1, -hist[-1] / H1
        else: a0, qh = 1.5 / H1, (-2 * hist[-1] + 0.5 * hist[-2]) / H1
        if m >= 2 and pred != 'none':
            (Xa, wa), (Xb, wb) = sol[-1], sol[-2]; rho = 1.0
            if pred == 'dmd' and m >= 3:
                Xc, wc = sol[-3]; d1 = np.append((Xa - Xb).ravel(), (wa - wb) * 1e-5); d0 = np.append((Xb - Xc).ravel(), (wb - wc) * 1e-5)
                rho = float(np.clip(d1 @ d0 / max(d0 @ d0, 1e-300), 0.0, 2.0))
            X = Xa + rho * (Xa - Xb); w = wa + rho * (wa - wb)
        for it in range(60):
            v, il = X[:, 0], X[:, 1]; q = np.stack([c * v, LV * il], axis=1)
            f = np.stack([il + (S2.GV - S2.GA) * v + S2.G3 * v**3, -v], axis=1); dq = Dh @ q
            R = (a0 * q + qh + w * dq + f).ravel(); n = 2 * S + 1; J = np.zeros((n, n))
            for s in range(S):
                J[2 * s, 2 * s] = S2.GV - S2.GA + 3 * S2.G3 * v[s]**2; J[2 * s, 2 * s + 1] = 1.0; J[2 * s + 1, 2 * s] = -1.0
            J[:2 * S, :2 * S] += w * np.kron(Dh, Cm) + a0 * np.kron(np.eye(S), Cm)
            J[:2 * S, 2 * S] = dq.ravel(); J[2 * S, 0:2 * S:2] = np.sin(tau)
            dlt = np.linalg.solve(J, -np.append(R, np.sin(tau) @ v)); newton += 1
            X = X + dlt[:2 * S].reshape(S, 2); w += dlt[2 * S]
            if np.abs(dlt[:2 * S]).max() < TOL: break
        per.append(it + 1); hist.append(np.stack([c * X[:, 0], LV * X[:, 1]], axis=1)); sol.append((X.copy(), w)); amp.append(np.abs(X[:, 0]).max())
    return newton, per, amp


print('\n== (c) warped envelope of the tuned VCO (K=8): Newton iterations over the slow axis, by start predictor')
for TOL, tl in ((1e-11, 'converged to 1e-11'), (1e-6, 'converged to 1e-6 (SPICE-like)')):
    for H1 in (2.5e-4, 1e-4):
        out = []
        for pred in ('none', 'lin', 'dmd'):
            nt, per, amp = wampde_pred(8, H1, pred); out.append(f'{pred}: total {nt}, mean per step after the third {np.mean(per[3:]):.2f}, first step {per[0]}')
        print(f'  {tl}, slow step {H1*1e6:.0f} us ({int(round(S2.TEND/H1))} steps): ' + ' | '.join(out))
print(f'cpu: (a) {ta:.1f} s, (b) {tb:.1f} s, (c) {time.process_time()-t0-ta-tb:.1f} s')
