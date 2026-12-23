#!/usr/bin/env python3
"""s3_pnoise.py -- independent verification of the collection's PNOISE figure (analyses/09 section 3):
20.999 nV/rtHz at 1 kHz with the 10 kHz pump A = 0.1, against 20.745 with no pump.

Route 0  re-implementation from the text: harmonic balance (K harmonics, collocation), conversion
         matrix at 1 kHz, ONE adjoint solve, noise folded over sidebands -K..K.
Route 1  deterministic brute force on the NONLINEAR circuit: for every source s and sideband k one
         transient lane with the modulated tone  eps * sqrt(S_s(x(t))) * cos(2 pi (f + k f0) t)
         injected; the 1 kHz component of v_out gives |H_sk|; total = sum |H_sk|^2.  No conversion
         matrix, no adjoint, no linearisation.
Route 2  paired transient-noise Monte Carlo on the trapezoid-discretised LPTV system: the same white
         samples drive the pumped and the unpumped circuit; Hann periodograms at 1 kHz.
usage: s3_pnoise.py [route1 steps per pump period=200] [mc lanes=2500] [mc windows=8]
"""
import sys, time
import numpy as np

kB = 1.380649e-23; qe = 1.602176634e-19; TEMP = 300.0; VT = kB * TEMP / qe
RD, RE, RL, RS, LH, C0, AC, KP, VTH, LAM, IS, BF, BR, GAMMA, VDD = 4e3, 1e3, 1e3, 10.0, 1e-3, 100e-9, 0.1, 2e-3, 0.5, 0.05, 1e-14, 100.0, 2.0, 2.0 / 3.0, 5.0
F0 = 1e4; W0 = 2 * np.pi * F0; FS = 1e3; WS = 2 * np.pi * FS
NAMES = ['RD', 'RE', 'RL', 'Rs', 'M1', 'Qc', 'Qb']
ROWS = np.array([[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1], [1, 0, 0, 0], [0, 1, 0, 0], [-1, 1, 0, 0]], float)


def ev(x, u):
    """x (M,4), u (M,) -> f (M,4), q (M,4), G (M,4,4), C (M,4,4), m (M,7) = sqrt of the one-sided noise PSDs"""
    vd, ve, vo, il = x[:, 0], x[:, 1], x[:, 2], x[:, 3]
    vov = u - VTH
    sat = vd >= vov
    core = KP * (vov * vd - 0.5 * vd * vd)
    ID = np.where(sat, 0.5 * KP * vov**2 * (1 + LAM * vd), core * (1 + LAM * vd))
    gm = np.where(sat, KP * vov * (1 + LAM * vd), KP * vd * (1 + LAM * vd))
    gds = np.where(sat, 0.5 * KP * vov**2 * LAM, KP * (vov - vd) * (1 + LAM * vd) + core * LAM)
    off = vov <= 0
    ID = np.where(off, 0.0, ID); gm = np.where(off, 0.0, gm); gds = np.where(off, 0.0, gds)
    eF = np.exp((vd - ve) / VT); eR = np.exp((vd - VDD) / VT)
    IF = IS * (eF - 1); IR = IS * (eR - 1); gF = IS * eF / VT; gR = IS * eR / VT
    IB = IF / BF + IR / BR; IC = IF - IR * (1 + 1 / BR); IE = IC + IB
    M = x.shape[0]
    f = np.empty((M, 4))
    f[:, 0] = (vd - VDD) / RD + ID + IB
    f[:, 1] = ve / RE - IE + il
    f[:, 2] = -il + vo / RL
    f[:, 3] = -(ve - vo) + RS * il
    q = np.zeros((M, 4)); q[:, 2] = C0 * (vo + 0.5 * AC * vo * vo); q[:, 3] = LH * il
    G = np.zeros((M, 4, 4))
    G[:, 0, 0] = 1 / RD + gds + gF / BF + gR / BR; G[:, 0, 1] = -gF / BF
    G[:, 1, 0] = -(gF * (1 + 1 / BF) - gR); G[:, 1, 1] = 1 / RE + gF * (1 + 1 / BF); G[:, 1, 3] = 1.0
    G[:, 2, 2] = 1 / RL; G[:, 2, 3] = -1.0
    G[:, 3, 1] = -1.0; G[:, 3, 2] = 1.0; G[:, 3, 3] = RS
    C = np.zeros((M, 4, 4)); C[:, 2, 2] = C0 * (1 + AC * vo); C[:, 3, 3] = LH
    one = np.ones(M)
    m = np.sqrt(np.stack([4 * kB * TEMP / RD * one, 4 * kB * TEMP / RE * one, 4 * kB * TEMP / RL * one, 4 * kB * TEMP * RS * one,
                          4 * kB * TEMP * GAMMA * gm, 2 * qe * np.abs(IC), 2 * qe * np.abs(IB)], axis=1))
    return f, q, G, C, m


def dcop(u):
    x = np.array([[3.6, 2.9, 2.86, 2.86e-3]])
    for _ in range(200):
        f, q, G, C, m = ev(x, np.array([u]))
        dx = np.linalg.solve(G[0], -f[0])
        s = min(1.0, 0.1 / max(abs(dx[0] - dx[1]), 1e-30))
        x = x + s * dx
        if np.abs(dx).max() < 1e-13:
            break
    return x[0]


def dmat(N):
    D = np.zeros((N, N))
    for n in range(N):
        for k in range(N):
            if n != k:
                D[n, k] = 0.5 * W0 * (-1) ** (n - k) / np.sin(np.pi * (n - k) / N)
    return D


def hb(A, K):
    N = 2 * K + 1; t = np.arange(N) / (N * F0); u = 1.0 + A * np.cos(W0 * t); D = dmat(N)
    X = np.tile(dcop(1.0), (N, 1)); its = 0
    for its in range(1, 60):
        f, q, G, C, m = ev(X, u)
        R = (D @ q + f).ravel()
        J = np.zeros((4 * N, 4 * N))
        for n in range(N):
            J[4 * n:4 * n + 4, 4 * n:4 * n + 4] += G[n]
            for k in range(N):
                J[4 * n:4 * n + 4, 4 * k:4 * k + 4] += D[n, k] * C[k]
        dx = np.linalg.solve(J, -R).reshape(N, 4)
        s = min(1.0, 0.1 / max(np.abs(dx[:, 0] - dx[:, 1]).max(), 1e-30))
        X = X + s * dx
        if np.abs(dx).max() < 1e-12:
            break
    return t, u, X, D, its


def pnoise_cm(A, K, Kfold=None):
    """Route 0. returns contrib[s, k] (V^2/Hz) for k = -Kfold..Kfold."""
    Kfold = K if Kfold is None else Kfold
    t, u, X, D, its = hb(A, K); N = 2 * K + 1
    f, q, G, C, m = ev(X, u)
    J = np.zeros((4 * N, 4 * N), complex)
    for n in range(N):
        J[4 * n:4 * n + 4, 4 * n:4 * n + 4] += G[n] + 1j * WS * C[n]
        for k in range(N):
            J[4 * n:4 * n + 4, 4 * k:4 * k + 4] += D[n, k] * C[k]
    c = np.zeros(4 * N, complex); c[2::4] = 1.0 / N
    y = np.linalg.solve(J.T, c).reshape(N, 4)
    ks = np.arange(-Kfold, Kfold + 1)
    out = np.zeros((7, len(ks)))
    for s in range(7):
        w = (y @ ROWS[s]) * m[:, s]
        for i, k in enumerate(ks):
            out[s, i] = abs(np.sum(w * np.exp(1j * k * W0 * t))) ** 2
    return out, its


def tran_lanes(ufun, x0, h, nsteps, rec_from, injector=None, keep_x=False):
    """batched trapezoid; returns v_out (or all x) of every lane for steps >= rec_from, and Newton iterations."""
    M = x0.shape[0]; x = x0.copy(); xprev = x.copy()
    f, q, G, C, m = ev(x, ufun(0.0))
    inj = injector(0.0, m) if injector else 0.0
    qd = -(f - inj); qd[:, :2] = 0.0
    rec = np.empty((nsteps - rec_from + 1, M, 4 if keep_x else 1)); iters = 0
    for n in range(1, nsteps + 1):
        t = n * h; u = ufun(t); xn = 2 * x - xprev if n > 1 else x.copy()
        for it in range(12):
            f, qn, G, C, m = ev(xn, u)
            inj = injector(t, m) if injector else 0.0
            F = 2 * (qn - q) / h - qd + f - inj
            dx = np.linalg.solve(2 * C / h + G, -F[..., None])[..., 0]
            xn = xn + dx; iters += 1
            if np.abs(dx).max() < 1e-12:
                break
        qn = np.zeros((M, 4)); qn[:, 2] = C0 * (xn[:, 2] + 0.5 * AC * xn[:, 2] ** 2); qn[:, 3] = LH * xn[:, 3]
        qd = 2 * (qn - q) / h - qd; qd[:, :2] = 0.0
        q = qn; xprev = x; x = xn
        if n >= rec_from:
            rec[n - rec_from] = xn if keep_x else xn[:, 2:3]
    return rec, iters


def route1(A, Kfold, npp):
    """Brute-force sideband injection, nonlinear transient lanes."""
    h = 1 / (F0 * npp); nset = 20 * npp; nwin = 10 * npp          # 2 ms settle, 1 ms window (one 1 kHz period)
    ks = np.arange(-Kfold, Kfold + 1)
    src = np.repeat(np.arange(7), len(ks)); kk = np.tile(ks, 7)
    M = 1 + len(src)
    x0 = np.tile(dcop(1.0 + A), (M, 1))
    _, _, _, _, m0 = ev(x0[:1], np.array([1.0 + A]))
    amp = np.where(src == 3, 1e-5, 1e-6)                           # volts for the series source, amps otherwise
    eps = amp / m0[0, src]
    wl = 2 * np.pi * (FS + kk * F0)
    lane = np.arange(1, M)

    def injector(t, m):
        out = np.zeros((M, 4))
        out[1:] = (eps * m[lane, src] * np.cos(wl * t))[:, None] * ROWS[src]
        return out
    rec, iters = tran_lanes(lambda t: 1.0 + A * np.cos(W0 * t), x0, h, nset + nwin, nset + 1, injector)
    vo = rec[:nwin, :, 0]
    tt = (nset + 1 + np.arange(nwin)) * h
    d = vo[:, 1:] - vo[:, :1]
    a = 2.0 / nwin * (np.exp(-1j * WS * tt) @ d)
    return ((np.abs(a) / eps) ** 2).reshape(7, len(ks)), iters, M


def orbit(A, npp):
    h = 1 / (F0 * npp)
    rec, _ = tran_lanes(lambda t: 1.0 + A * np.cos(W0 * t), dcop(1.0 + A)[None, :], h, 60 * npp, 59 * npp, None, keep_x=True)
    X = rec[:npp, 0, :]                                             # steps 59*npp .. 60*npp-1, phase = n mod npp
    ph = (59 * npp + np.arange(npp)) % npp
    Xo = np.empty_like(X); Xo[ph] = X
    t = np.arange(npp) * h
    f, q, G, C, m = ev(Xo, 1.0 + A * np.cos(W0 * t))
    return G, C, m, np.abs(rec[npp, 0, :] - rec[0, 0, :]).max()


def route2(npp, L, nwin_count, seed=1):
    h = 1 / (F0 * npp); sig = np.sqrt(1 / (2 * h))
    sysm = []
    for A in (0.0, 0.1):
        G, C, m, per = orbit(A, npp)
        Ainv = np.linalg.inv(2 * C / h + G)
        M1 = np.empty((npp, 4, 4)); M2 = np.empty((npp, 4, 4)); B = np.empty((npp, 7, 4)); GT = np.empty((npp, 4, 4))
        for n in range(npp):
            n1 = (n + 1) % npp
            M1[n] = (Ainv[n1] @ (2 / h * C[n])).T
            M2[n] = Ainv[n1].T
            B[n] = sig * m[n1][:, None] * ROWS
            GT[n] = G[n1].T
        sysm.append((M1, M2, B, GT, per))
    rng = np.random.default_rng(seed)
    nw = 20 * npp                                                   # 2 ms Hann window
    win = np.hanning(nw + 1)[:nw]; wss = np.sum(win**2)
    dx = [np.zeros((L, 4)), np.zeros((L, 4))]; qd = [np.zeros((L, 4)), np.zeros((L, 4))]
    P = np.zeros((2, L, nwin_count)); acc = np.zeros((2, L), complex)
    nset = 10 * npp; step = 0; dmask = np.array([0.0, 0.0, 1.0, 1.0])
    total = nset + nw * nwin_count
    for step in range(total):
        n = step % npp
        w = rng.standard_normal((L, 7), dtype=np.float32).astype(np.float64)
        j = step - nset
        for s in (0, 1):
            M1, M2, B, GT, _ = sysm[s]
            b = w @ B[n]
            d1 = dx[s] @ M1[n] + (qd[s] + b) @ M2[n]
            qd[s] = (b - d1 @ GT[n]) * dmask
            dx[s] = d1
            if j >= 0:
                jw = j % nw
                acc[s] += win[jw] * np.exp(-1j * WS * (step + 1) * h) * d1[:, 2]
                if jw == nw - 1:
                    P[s, :, j // nw] = 2 * h * np.abs(acc[s]) ** 2 / wss
                    acc[s] = 0
    return P, sysm[0][4], sysm[1][4]


if __name__ == '__main__':
    npp = int(sys.argv[1]) if len(sys.argv) > 1 else 200
    L = int(sys.argv[2]) if len(sys.argv) > 2 else 2500
    NW = int(sys.argv[3]) if len(sys.argv) > 3 else 8
    t0 = time.process_time()
    print("== Route 0: conversion matrix + one adjoint solve (re-implemented from the text)")
    c0, _ = pnoise_cm(1e-6, 8); tot0 = c0.sum()
    print(f"  A=1e-6 K=8 : {np.sqrt(tot0)*1e9:.4f} nV/rtHz   (collection: 20.7449)")
    ref = None
    for K in (8, 12, 16, 24):
        c, its = pnoise_cm(0.1, K); tot = c.sum(); sh = c.sum(axis=1) / tot * 100
        print(f"  A=0.1  K={K:2d}: {np.sqrt(tot)*1e9:.4f} nV/rtHz  HB Newton its {its}  shares % " + " ".join(f"{n}={v:.2f}" for n, v in zip(NAMES, sh)))
        if K == 16:
            ref = c
    print("  collection: 20.999 nV/rtHz; RD 11.43, M1 35.14, Qb 52.72, Qc 0.66")
    cm10, _ = pnoise_cm(0.1, 16, Kfold=10)
    print(f"  cpu {time.process_time()-t0:.1f}s")
    for nn in (npp, 2 * npp):
        t1 = time.process_time()
        r1, iters, M = route1(0.1, 10, nn)
        tot1 = r1.sum(); sh = r1.sum(axis=1) / tot1 * 100
        rel = np.abs(np.sqrt(r1) - np.sqrt(cm10)).max() / np.sqrt(cm10).max()
        print(f"== Route 1: brute-force sideband injection, {M} nonlinear lanes, {nn} steps/pump period, {30*nn} steps, {iters} lane-batched Newton iterations")
        print(f"  A=0.1: {np.sqrt(tot1)*1e9:.4f} nV/rtHz  shares % " + " ".join(f"{n}={v:.2f}" for n, v in zip(NAMES, sh)))
        print(f"  vs route 0 (K=16, sidebands -10..10: {np.sqrt(cm10.sum())*1e9:.4f}): total differs {(np.sqrt(tot1)/np.sqrt(cm10.sum())-1)*100:+.4f} %; worst |H_sk| difference {rel*100:.4f} % of the largest |H|")
        print(f"  share of sidebands |k|>=2: {100*(r1.sum()-r1[:, 9:12].sum())/tot1:.3f} %; k=0 only: {np.sqrt(r1[:, 10].sum())*1e9:.4f} nV/rtHz   cpu {time.process_time()-t1:.1f}s")
    t1 = time.process_time()
    P, per0, per1 = route2(npp, L, NW)
    n = L * NW
    m0 = P[0].mean(); m1 = P[1].mean()
    a0 = P[0].sum(axis=1); a1 = P[1].sum(axis=1); R = a1.sum() / a0.sum()
    seR = np.sqrt(np.sum((a1 - R * a0) ** 2)) / a0.sum()
    rho = np.corrcoef(P[0].ravel(), P[1].ravel())[0, 1]
    print(f"== Route 2: paired transient-noise Monte Carlo, {L} lanes x {NW} Hann windows of 2 ms = {n} periodograms, {npp} steps/period (orbit periodicity defect {per1:.1e} V)")
    print(f"  no pump : {np.sqrt(m0)*1e9:.3f} +- {np.sqrt(m0)*1e9/(2*np.sqrt(n)):.3f} nV/rtHz   (stationary analysis: 20.745)")
    print(f"  A=0.1   : {np.sqrt(m1)*1e9:.3f} +- {np.sqrt(m1)*1e9/(2*np.sqrt(n)):.3f} nV/rtHz   (route 0: {np.sqrt(ref.sum())*1e9:.3f})")
    print(f"  paired amplitude ratio pump/no pump: {np.sqrt(R):.5f} +- {0.5*seR/np.sqrt(R):.5f}   (route 0: {np.sqrt(ref.sum()/tot0):.5f}; collection 20.999/20.745 = {20.999/20.745:.5f}); periodogram correlation {rho:.3f}")
    print(f"  cpu {time.process_time()-t1:.1f}s")
