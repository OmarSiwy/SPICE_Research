#!/usr/bin/env python3
"""s3_periodic.py -- periodic steady state: what it costs, counted.

(a) Harmonic balance on a driven diode-RC ladder (N nodes, K harmonics, S = 2K+1 samples, written in
    the time-spectral / collocation basis, which is unitarily equivalent to the harmonic basis):
    GMRES iterations per Newton step for
      none   no preconditioner
      P1     block diagonal in harmonics, G_avg + j k w C_avg          (the incumbent: ESpice mhb_newton.zig)
      P2     time-domain periodic backward-Euler sweep (two passes)    (uses G(t_n), C(t_n) sample by sample)
      P12    P1 then P2 on the remaining residual (multiplicative)
(b) Shooting on the same ladder: dense monodromy (N sensitivity right-hand sides per step) against
    matrix-free GMRES on (I - M); Floquet multipliers.
(c) Oscillator (the collection's Van der Pol LC): Newton iterations of autonomous HB with a pointwise
    phase condition, HB with an integral (orthogonality) phase condition, and shooting with unknown
    period, from good and poor starting guesses.
"""
import time
import numpy as np

VT = 0.025852


def gmres(matvec, b, prec=None, tol=1e-8, maxit=250):
    beta = np.linalg.norm(b)
    V = [b / beta]; Z = []; H = np.zeros((maxit + 2, maxit + 1))
    for j in range(maxit):
        z = prec(V[j]) if prec else V[j]
        Z.append(z); w = matvec(z)
        for i in range(j + 1):
            H[i, j] = V[i] @ w; w = w - H[i, j] * V[i]
        H[j + 1, j] = np.linalg.norm(w)
        e1 = np.zeros(j + 2); e1[0] = beta
        y = np.linalg.lstsq(H[:j + 2, :j + 1], e1, rcond=None)[0]
        rn = np.linalg.norm(H[:j + 2, :j + 1] @ y - e1)
        if rn / beta < tol or H[j + 1, j] < 1e-300:
            break
        V.append(w / H[j + 1, j])
    x = sum(yi * zi for yi, zi in zip(y, Z))
    return x, j + 1, rn / beta < tol


# ---------------------------------------------------------------- the driven diode ladder
class Ladder:
    def __init__(s, N, A, f0=1e5):
        s.N, s.A, s.f0, s.w = N, A, f0, 2 * np.pi * f0
        g = 1e-3; s.c = 1e-9; s.IS = 1e-14; s.gl = 1e-5; s.g0 = g
        Gl = np.zeros((N, N))
        for i in range(N - 1):
            Gl[i, i] += g; Gl[i + 1, i + 1] += g; Gl[i, i + 1] -= g; Gl[i + 1, i] -= g
        Gl[0, 0] += g; Gl += s.gl * np.eye(N); s.Gl = Gl

    def ev(s, X, t):
        e = np.exp(np.minimum(X / VT, 60.0))
        f = X @ s.Gl.T + s.IS * (e - 1)
        f[:, 0] -= s.g0 * s.A * np.cos(s.w * t)
        G = np.tile(s.Gl, (X.shape[0], 1, 1))
        idx = np.arange(s.N); G[:, idx, idx] += s.IS * e / VT
        return f, s.c * X, G


def dmat(S, w):
    D = np.zeros((S, S))
    for n in range(S):
        for k in range(S):
            if n != k:
                D[n, k] = 0.5 * w * (-1) ** (n - k) / np.sin(np.pi * (n - k) / S)
    return D


def hb_ladder(N, A, K):
    ck = Ladder(N, A); S = 2 * K + 1; t = np.arange(S) / (S * ck.f0); D = dmat(S, ck.w); h = 1 / (S * ck.f0)
    X = np.zeros((S, N)); newton = 0; rows = []
    for Ac in (A / 8, A / 4, A / 2, A):                              # source stepping
        ck.A = Ac
        for it in range(80):
            f, q, G = ck.ev(X, t)
            R = (D @ q + f).ravel()
            J = np.zeros((S * N, S * N))
            for n in range(S):
                J[n * N:(n + 1) * N, n * N:(n + 1) * N] = G[n]
            J += np.kron(D, ck.c * np.eye(N))
            dx = np.linalg.solve(J, -R); newton += 1
            if Ac == A:
                Gavg = G.mean(axis=0); kk = np.fft.fftfreq(S, 1.0 / S)
                P1inv = np.array([np.linalg.inv(Gavg + 1j * k * ck.w * ck.c * np.eye(N)) for k in kk])
                Ainv = np.array([np.linalg.inv(G[n] + ck.c / h * np.eye(N)) for n in range(S)])

                def p1(v):
                    Vh = np.fft.fft(v.reshape(S, N), axis=0)
                    return np.fft.ifft(np.einsum('kij,kj->ki', P1inv, Vh), axis=0).real.ravel()

                def p2(v):
                    r = v.reshape(S, N); x = np.zeros((S, N)); prev = np.zeros(N)
                    for sweep in range(2):
                        for n in range(S):
                            prev = Ainv[n] @ (r[n] + ck.c / h * prev); x[n] = prev
                    return x.ravel()

                def p12(v):
                    z = p1(v); return z + p2(v - J @ z)
                row = []
                for pc in (None, p1, p2, p12):
                    _, its, ok = gmres(lambda v: J @ v, -R, pc, 1e-8, 250)
                    row.append(its if ok else -its)
                rows.append(row)
            sc = min(1.0, 0.3 / max(np.abs(dx).max(), 1e-30))
            X = X + sc * dx.reshape(S, N)
            if np.abs(dx).max() < 1e-10:
                break
    f, q, G = ck.ev(X, t)
    gd = ck.IS * np.exp(X / VT) / VT
    return X, newton, np.array(rows), gd.max() / 1e-3, np.abs(np.fft.fft(X[:, 0]))[1] * 2 / S


def shoot_ladder(N, A, Tp):
    ck = Ladder(N, A); h = 1 / (ck.f0 * Tp); I = np.eye(N); cI = 2 * ck.c / h * I

    def period(x0, want_M):
        x = x0.copy(); f, q, G = ck.ev(x[None], np.array([0.0])); fprev = f[0]
        Ms = []; nit = 0
        for n in range(1, Tp + 1):
            t = np.array([n * h]); xn = x.copy()
            for it in range(50):
                f, q, G1 = ck.ev(xn[None], t)
                F = 2 * ck.c * (xn - x) / h + f[0] + fprev
                dx = np.linalg.solve(cI + G1[0], -F)
                sc = min(1.0, 0.3 / max(np.abs(dx).max(), 1e-30)); xn = xn + sc * dx; nit += 1
                if np.abs(dx).max() < 1e-11:
                    break
            f1, q, G1 = ck.ev(xn[None], t)
            if want_M:
                f0_, q0, G0 = ck.ev(x[None], t)
                Ms.append((np.linalg.inv(cI + G1[0]), cI - G0[0]))
            x = xn; fprev = f1[0]
        return x, Ms, nit

    x0 = np.zeros(N); out = []
    for sh in range(30):
        xT, Ms, nit = period(x0, True)
        r = xT - x0

        def mv(v):
            for Ai, Bm in Ms:
                v = Ai @ (Bm @ v)
            return v
        dxg, its, ok = gmres(lambda v: v - mv(v), r, None, 1e-6, N + 2)
        M = np.eye(N)
        for Ai, Bm in Ms:
            M = Ai @ (Bm @ M)
        mu = np.sort(np.abs(np.linalg.eigvals(M)))[::-1]
        out.append((np.abs(r).max(), its, mu[0], int((mu > 0.1).sum()), nit))
        x0 = x0 + np.linalg.solve(np.eye(N) - M, r)
        if np.abs(r).max() < 1e-9:
            break
    return out


# ---------------------------------------------------------------- the Van der Pol LC oscillator
LV, CV, GV, GA, G3 = 1e-3, 100e-9, 1e-3, 2e-3, 1.3333e-3


def vdp(X):
    v, il = X[:, 0], X[:, 1]
    f = np.stack([il + GV * v - GA * v + G3 * v**3, -v], axis=1)
    q = np.stack([CV * v, LV * il], axis=1)
    G = np.zeros((len(v), 2, 2)); G[:, 0, 0] = GV - GA + 3 * G3 * v**2; G[:, 0, 1] = 1.0; G[:, 1, 0] = -1.0
    return f, q, G


def hb_osc(a0, w0, K, phase):
    S = 2 * K + 1; tau = 2 * np.pi * np.arange(S) / S; Dh = dmat(S, 1.0)
    X = np.stack([a0 * np.cos(tau), a0 / (w0 * LV) * np.sin(tau)], axis=1); w = w0
    Cm = np.diag([CV, LV])
    for it in range(1, 200):
        f, q, G = vdp(X)
        dq = Dh @ q
        R = (w * dq + f).ravel()
        J = np.zeros((2 * S + 1, 2 * S + 1))
        for n in range(S):
            J[2 * n:2 * n + 2, 2 * n:2 * n + 2] = G[n]
        J[:2 * S, :2 * S] += w * np.kron(Dh, Cm)
        J[:2 * S, 2 * S] = dq.ravel()
        if phase == 'point':                                  # sin_1 coefficient of v stays zero
            J[2 * S, 0:2 * S:2] = np.sin(tau); rp = np.sin(tau) @ X[:, 0]
        else:                                                 # integral: the update is orthogonal to dX/dtau
            J[2 * S, :2 * S] = (Dh @ X).ravel(); rp = 0.0
        d = np.linalg.solve(J, -np.append(R, rp))
        X = X + d[:2 * S].reshape(S, 2); w = w + d[2 * S]
        if not np.isfinite(w) or abs(w) > 1e9:
            return it, np.nan, np.nan
        if np.abs(d[:2 * S]).max() < 1e-10 and abs(d[2 * S]) < 1e-4:
            break
    return it, 2 * np.pi / w, np.abs(X[:, 0]).max()


def shoot_osc(v0, T0, Tp):
    v, T = v0, T0
    Cm = np.diag([CV, LV])
    for it in range(1, 200):
        h = T / Tp; x = np.array([v, 0.0]); Sx = np.eye(2)
        f, q, G = vdp(x[None]); fp, Gp = f[0], G[0]
        for n in range(Tp):
            xn = x.copy()
            for k in range(40):
                f, q, G1 = vdp(xn[None])
                dx = np.linalg.solve(2 * Cm / h + G1[0], -(2 * Cm @ (xn - x) / h + f[0] + fp)); xn = xn + dx
                if np.abs(dx).max() < 1e-13:
                    break
            f, q, G1 = vdp(xn[None])
            Sx = np.linalg.solve(2 * Cm / h + G1[0], (2 * Cm / h - Gp) @ Sx)
            x = xn; fp, Gp = f[0], G1[0]
        xdot = -np.linalg.solve(Cm, fp)
        R = np.array([x[0] - v, x[1]])
        J = np.array([[Sx[0, 0] - 1, xdot[0]], [Sx[1, 0], xdot[1]]])
        d = np.linalg.solve(J, -R); v += d[0]; T += d[1]
        if not np.isfinite(T) or T <= 0 or abs(v) > 1e3:
            return it, np.nan, np.nan
        if abs(d[0]) < 1e-10 and abs(d[1]) < 1e-14:
            break
    return it, T, v


if __name__ == '__main__':
    t0 = time.process_time()
    print("== (a) HB on the diode ladder: GMRES iterations per Newton step at full drive (tol 1e-8; a negative number = not converged in 250)")
    print("   N   K   A(V)  gd_max/g_series  Newton(all levels)   none: med max |  P1: med max |  P2: med max | P12: med max")
    for N, K, A in ((12, 8, 0.3), (12, 16, 1.0), (12, 24, 2.0), (24, 16, 1.0), (12, 24, 4.0)):
        X, newton, rows, ratio, fund = hb_ladder(N, A, K)
        ar = np.abs(rows); fail = (rows < 0).any(axis=0)
        print(f"  {N:3d} {K:3d} {A:5.1f} {ratio:12.1f} {newton:10d}        " + " | ".join(f"{int(np.median(ar[:, j])):4d} {ar[:, j].max():4d}{'*' if fail[j] else ' '}" for j in range(4)))
    print(f"   cpu {time.process_time()-t0:.1f}s   (* = at least one Newton step did not reach 1e-8 in 250 iterations)")
    t1 = time.process_time()
    print("== (b) shooting on the diode ladder, trapezoid, 200 steps per period")
    for N, A in ((12, 2.0), (24, 1.0), (48, 1.0)):
        out = shoot_ladder(N, A, 200)
        print(f"  N={N:3d} A={A}: shooting-Newton iterations {len(out)}; matrix-free GMRES iterations per shooting step {[o[1] for o in out]} against N={N} dense sensitivity columns; "
              f"largest |Floquet multiplier| {out[-1][2]:.3f}, multipliers above 0.1: {out[-1][3]}; step-Newton iterations per period {out[-1][4]}")
    print(f"   cpu {time.process_time()-t1:.1f}s")
    print("== (c) Van der Pol oscillator (T = 62.9 us, amplitude 1 V): Newton iterations (nan = diverged or wrong orbit)")
    wn = 1 / np.sqrt(LV * CV)
    print("   guess (amplitude V, period error)   HB pointwise phase   HB integral phase   shooting (v0, T)")
    for a0, dT in ((0.8, 0.0), (0.5, 0.0), (0.2, 0.0), (2.0, 0.0), (0.8, 0.1), (0.8, -0.1), (0.5, 0.3), (3.0, 0.2)):
        w0 = wn / (1 + dT)
        r1 = hb_osc(a0, w0, 8, 'point'); r2 = hb_osc(a0, w0, 8, 'integral'); r3 = shoot_osc(a0, 2 * np.pi / w0, 200)
        fmt = lambda r: f"{r[0]:3d} its T={r[1]*1e6:7.3f}us a={r[2]:6.3f}"
        print(f"   a={a0:3.1f} dT={dT:+.1f} :  {fmt(r1)} | {fmt(r2)} | {fmt(r3)}")
