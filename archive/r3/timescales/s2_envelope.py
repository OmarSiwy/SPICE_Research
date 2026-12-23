#!/usr/bin/env python3
"""s2_envelope.py -- separated time scales when the fast period moves, and a switching converter.

(1) VCO being tuned: Van der Pol LC oscillator (the collection's A08 device, weaker pump so the
    amplitude has a 2 ms time constant) whose capacitor falls 100 nF -> 60 nF between 2 and 6 ms
    (15.9 -> 20.5 kHz).  Reference: RK4, 400 steps per cycle.
      a. quasi-static: autonomous harmonic balance at each control value (no d/dt1 term)
      b. unwarped MPDE (the collection's A10 form: fixed fast frequency), BDF2 on the slow axis
      c. warped MPDE (WaMPDE): the local frequency is an unknown, one phase condition
      d. cycle-map envelope following with unknown period (time-domain fast axis, Heun over m cycles)
(2) Synchronous buck converter, 2 MHz, saturating inductor, a per-cycle digital PI controller
    (the duty is discrete state updated once per cycle), soft start then a load step:
    cycle-map envelope following (implicit trapezoid over m cycles, chord Newton) against the
    brute-force cycle-by-cycle run.
"""
import time
import numpy as np

LV, GV, GA, G3, C0 = 1e-3, 1e-3, 1.1e-3, 1.3333e-3, 100e-9
TEND = 10e-3
EXACT_SUM = True      # weights of the exact sum of a linearly varying cycle increment; False = the differential trapezoid


def cap(t):
    u = np.clip((t - 2e-3) / 4e-3, 0.0, 1.0)
    return C0 * (1 - 0.4 * (3 * u * u - 2 * u**3)), C0 * (-0.4) * (6 * u - 6 * u * u) / 4e-3


def rhs(t, v, il):
    c, cd = cap(t)
    return -(il + (GV - GA) * v + G3 * v**3 + cd * v) / c, v / LV


def rk4(t, v, il, h):
    a1, b1 = rhs(t, v, il); a2, b2 = rhs(t + h / 2, v + h / 2 * a1, il + h / 2 * b1)
    a3, b3 = rhs(t + h / 2, v + h / 2 * a2, il + h / 2 * b2); a4, b4 = rhs(t + h, v + h * a3, il + h * b3)
    return v + h / 6 * (a1 + 2 * a2 + 2 * a3 + a4), il + h / 6 * (b1 + 2 * b2 + 2 * b3 + b4)


def reference(a0):
    """returns crossing times t_k (upward zero crossings of i_L) and v there (the cycle amplitude)."""
    h = 2 * np.pi * np.sqrt(LV * 0.6 * C0) / 400; t = 0.0; v, il = a0, 0.0; tk = [0.0]; ak = [a0]; n = 0
    while t < TEND + 2e-4:
        v1, il1 = rk4(t, v, il, h); n += 1
        if il < 0 <= il1:
            s = -il / (il1 - il); tk.append(t + s * h); ak.append(v + s * (v1 - v))
        t += h; v, il = v1, il1
    return np.array(tk), np.array(ak), n


def cycle(a, t, nst=100):
    """one cycle from the section (v = a, i_L = 0, rising): returns the next section point, and RK4 steps."""
    h = 2 * np.pi * np.sqrt(LV * cap(t)[0]) / nst; v, il = a, 0.0; k = 0
    while True:
        v1, il1 = rk4(t, v, il, h); k += 1
        if k > nst // 2 and il < 0 <= il1:
            s = -il / (il1 - il); return v + s * (v1 - v), t + s * h, k
        t += h; v, il = v1, il1


def dmat(S):
    D = np.zeros((S, S))
    for n in range(S):
        for k in range(S):
            if n != k:
                D[n, k] = 0.5 * (-1) ** (n - k) / np.sin(np.pi * (n - k) / S)
    return D


def wampde(K, H1, mode):
    """mode: 'warp' (omega unknown + phase condition), 'fixed' (omega frozen at its t=0 value), 'qs' (no d/dt1)."""
    S = 2 * K + 1; tau = 2 * np.pi * np.arange(S) / S; Dh = dmat(S); nsl = int(round(TEND / H1))
    X = np.stack([0.3 * np.cos(tau), 0.3 / (1e5 * LV) * np.sin(tau)], axis=1); w = 1e5
    hist = []; newton = 0; out = []
    for m in range(0, nsl + 1):
        t1 = m * H1; c, cd = cap(t1); Cm = np.diag([c, LV])
        if m == 0 or mode == 'qs':
            a0, qh = 0.0, 0.0
        elif m == 1:
            a0, qh = 1.0 / H1, -hist[-1] / H1
        else:
            a0, qh = 1.5 / H1, (-2 * hist[-1] + 0.5 * hist[-2]) / H1
        unknown_w = (mode != 'fixed') or m == 0
        for it in range(60):
            v, il = X[:, 0], X[:, 1]
            q = np.stack([c * v, LV * il], axis=1)
            f = np.stack([il + (GV - GA) * v + G3 * v**3, -v], axis=1)
            dq = Dh @ q
            R = (a0 * q + qh + w * dq + f).ravel()
            n = 2 * S + (1 if unknown_w else 0)
            J = np.zeros((n, n))
            for s in range(S):
                J[2 * s, 2 * s] = GV - GA + 3 * G3 * v[s]**2; J[2 * s, 2 * s + 1] = 1.0; J[2 * s + 1, 2 * s] = -1.0
            J[:2 * S, :2 * S] += w * np.kron(Dh, Cm) + a0 * np.kron(np.eye(S), Cm)
            rr = R
            if unknown_w:
                J[:2 * S, 2 * S] = dq.ravel(); J[2 * S, 0:2 * S:2] = np.sin(tau); rr = np.append(R, np.sin(tau) @ v)
            d = np.linalg.solve(J, -rr); newton += 1
            X = X + d[:2 * S].reshape(S, 2)
            if unknown_w:
                w += d[2 * S]
            if np.abs(d[:2 * S]).max() < 1e-11:
                break
        hist.append(np.stack([c * X[:, 0], LV * X[:, 1]], axis=1))
        V1 = np.fft.fft(X[:, 0])[1] * 2 / S
        out.append((t1, w, abs(V1), np.abs(X[:, 0]).max()))
    return np.array(out), newton, 2 * S + 1


def env_follow(a0, m):
    """Heun on the cycle index: two cycle integrations per m skipped cycles."""
    a, t = a0, 0.0; n = 0; pts = [(0, a, t)]; cyc = 0; steps = 0
    while t < TEND:
        a1, t1, k1 = cycle(a, t); da, dt = a1 - a, t1 - t; cyc += 1; steps += k1
        ap, tp = a + m * da, t + m * dt
        a2, t2, k2 = cycle(ap, tp); cyc += 1; steps += k2
        w0, w1 = ((m + 1) / 2, (m - 1) / 2) if EXACT_SUM else (m / 2, m / 2)
        a, t = a + w0 * da + w1 * (a2 - ap), t + w0 * dt + w1 * (t2 - tp); n += m
        pts.append((n, a, t))
    return np.array(pts), cyc, steps


# ---------------------------------------------------------------- buck converter with a per-cycle digital controller
VIN, L0, ISAT, RDCR, CB, TSW = 12.0, 4.7e-6, 6.0, 0.02, 47e-6, 0.5e-6
KPC, KIC = 0.05, 400.0
NCYC = 4000; K_SOFT = 1200; K_LOAD = 2600


def vref(k):
    return 6.0 * min(k / K_SOFT, 1.0)


def rload(k):
    return 6.0 if k < K_LOAD else 3.0


def buck_cycle(x, k, nsub=10):
    il, vc, xi = x
    e = vref(k) - vc
    d = min(max(KPC * e + xi, 0.02), 0.98)
    xi1 = xi + KIC * TSW * e
    R = rload(k)

    def fd(il, vc, vsw):
        return (vsw - vc - RDCR * il) * (1 + (il / ISAT) ** 2) / L0, (il - vc / R) / CB
    for vsw, dur in ((VIN, d * TSW), (0.0, (1 - d) * TSW)):
        h = dur / nsub
        for _ in range(nsub):
            a1, b1 = fd(il, vc, vsw); a2, b2 = fd(il + h / 2 * a1, vc + h / 2 * b1, vsw)
            a3, b3 = fd(il + h / 2 * a2, vc + h / 2 * b2, vsw); a4, b4 = fd(il + h * a3, vc + h * b3, vsw)
            il += h / 6 * (a1 + 2 * a2 + 2 * a3 + a4); vc += h / 6 * (b1 + 2 * b2 + 2 * b3 + b4)
    return np.array([il, vc, xi1])


def buck_envelope(rtol, mmax=400):
    """implicit trapezoid on the cycle index:  X(k+m) = X(k) + m/2 [ D(X(k),k) + D(X(k+m),k+m) ],  D = Phi - X."""
    sc = np.array([1.0, 6.0, 0.5]); x = np.zeros(3); k = 0; m = 1; evals = 0; pts = [(0, *x)]; Jc = None; rej = 0
    D0 = buck_cycle(x, 0) - x; evals += 1
    brk = [K_SOFT, K_LOAD, NCYC]
    while k < NCYC:
        m = int(max(1, min(m, mmax, min(b for b in brk if b > k) - k)))
        k1 = k + m; xp = x + m * D0; xn = xp.copy(); ok = False
        for it in range(8):
            D1 = buck_cycle(xn, k1) - xn; evals += 1
            w0, w1 = ((m + 1) / 2, (m - 1) / 2) if EXACT_SUM else (m / 2, m / 2)
            F = xn - x - w0 * D0 - w1 * D1
            if Jc is None or it == 3:                      # (re)build the cycle-map Jacobian by differences
                Jd = np.zeros((3, 3))
                for j in range(3):
                    dxj = np.zeros(3); dxj[j] = 1e-6 * sc[j]
                    Jd[:, j] = (buck_cycle(xn + dxj, k1) - (xn + dxj) - D1) / dxj[j]; evals += 1
                Jc = Jd
            dx = np.linalg.solve(np.eye(3) - w1 * Jc, -F); xn = xn + dx
            if np.abs(dx / sc).max() < 1e-7:
                ok = True; break
        err = np.abs((xn - xp) / (rtol * (np.abs(xn) + 0.01 * sc))).max() / 3 if ok else 1e9
        if ok and (err <= 1 or m == 1):
            x = xn; k = k1; pts.append((k, *x)); D0 = buck_cycle(x, k) - x; evals += 1
        else:
            rej += 1; Jc = None if not ok else Jc
        m = max(1, int(m * min(2.0, max(0.25, 0.9 / np.sqrt(max(err, 1e-9))))))
    return np.array(pts), evals, rej


if __name__ == '__main__':
    t0 = time.process_time()
    o0, _, _ = wampde(6, TEND, 'qs'); a_init = o0[0, 3]
    tk, ak, nref = reference(a_init)
    fk = 1 / np.diff(tk); tm = 0.5 * (tk[1:] + tk[:-1])
    ncyc = np.interp(TEND, tk, np.arange(len(tk)))
    print(f"== (1) VCO tuned 15.9 -> 20.5 kHz. reference: RK4, {nref} steps, {ncyc:.3f} cycles in 10 ms; amplitude {ak[0]:.4f} -> max {ak.max():.4f} -> {np.interp(TEND, tk, ak):.4f} V; f {fk[0]:.1f} -> {fk[-1]:.1f} Hz   cpu {time.process_time()-t0:.1f}s")
    print("   method                  slow steps  Newton its  unknowns  cycles integrated   max |df|/f     max amp err   phase err at 10 ms (cycles)")

    def report(name, o, newton, nunk):
        f_ref = np.interp(o[:, 0], tm, fk); a_ref = np.interp(o[:, 0], tk, ak)
        ph = np.concatenate([[0], np.cumsum(0.5 * (o[1:, 1] + o[:-1, 1]) * np.diff(o[:, 0]))]) / (2 * np.pi)
        sel = o[:, 0] > 1e-4
        print(f"   {name:22s} {len(o)-1:8d} {newton:10d} {nunk:9d} {'-':>12s}      {np.abs(o[sel,1]/(2*np.pi)/f_ref[sel]-1).max():.2e}      {np.abs(o[sel,3]-a_ref[sel]).max():.2e}     {ph[-1]-ncyc:+.4f}")
    for H1 in (1e-3, 0.5e-3, 0.25e-3):
        o, nw, nu = wampde(6, H1, 'qs'); report(f"quasi-static H1={H1*1e3:.2f}ms", o, nw, nu)
    for H1 in (1e-3, 0.5e-3, 0.25e-3, 0.125e-3):
        o, nw, nu = wampde(6, H1, 'warp'); report(f"WaMPDE K=6 H1={H1*1e3:.3f}ms", o, nw, nu)
    o, nw, nu = wampde(3, 0.25e-3, 'warp'); report("WaMPDE K=3 H1=0.250ms", o, nw, nu)
    for H1 in (0.25e-3, 0.02e-3, 0.005e-3):
        o, nw, nu = wampde(6, H1, 'fixed')
        a_ref = np.interp(o[:, 0], tk, ak)
        print(f"   unwarped MPDE H1={H1*1e6:5.0f}us {len(o)-1:6d} {nw:10d} {nu:9d} {'-':>12s}      (frequency frozen)  amp err max {np.abs(o[:,3]-a_ref).max():.2e}  final amp {o[-1,3]:.4f} against {a_ref[-1]:.4f}")
    for m, ex in ((8, False), (4, True), (8, True), (16, True), (32, True)):
        EXACT_SUM = ex
        p, cyc, st = env_follow(a_init, m)
        nn = p[:, 0]; ok = nn < len(tk) - 1
        terr = (p[ok, 2] - tk[nn[ok].astype(int)]); aerr = p[ok, 1] - ak[nn[ok].astype(int)]
        f_loc = np.interp(p[ok, 2], tm, fk)
        print(f"   cycle-map m={m:2d} {'sum-exact' if ex else 'diff-trap'} {len(p)-1:5d} {'-':>10s} {2:9d} {cyc:8d} ({st} RK4 steps)   -          {np.abs(aerr).max():.2e}     {np.abs(terr*f_loc).max():+.4f} (max over run)")
    print(f"   cpu {time.process_time()-t0:.1f}s")
    t1 = time.process_time()
    x = np.zeros(3); ref = [x.copy()]
    for k in range(NCYC):
        x = buck_cycle(x, k); ref.append(x.copy())
    ref = np.array(ref)
    print(f"== (2) buck converter: brute force {NCYC} cycles ({NCYC*20} RK4 steps); v_out at end {ref[-1,1]:.4f} V, peak i_L {ref[:,0].max():.3f} A   cpu {time.process_time()-t1:.1f}s")
    print("   rtol     envelope steps  rejected  cycle evaluations  saving   max |v_out err| (V)   max |i_L err| (A)")
    for rtol, ex in ((1e-3, False), (1e-2, True), (1e-3, True), (1e-4, True)):
        EXACT_SUM = ex
        p, ev, rej = buck_envelope(rtol); kk = p[:, 0].astype(int)
        print(f"   {rtol:.0e} {'sum-exact' if ex else 'diff-trap'} {len(p)-1:6d} {rej:9d} {ev:14d} {NCYC/ev:10.2f}      {np.abs(p[:,2]-ref[kk,1]).max():.3e}            {np.abs(p[:,1]-ref[kk,0]).max():.3e}")
    print(f"   cpu {time.process_time()-t1:.1f}s")
