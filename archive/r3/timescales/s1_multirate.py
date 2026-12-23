#!/usr/bin/env python3
"""s1_multirate.py  --  prototype of round 2's B5(iv) promotion rule for multirate.

Linear RC circuits  c x' + G x = b(t)  (diagonal c, pentadiagonal G, PWL sources).
Reference: the EXACT solution by eigen-decomposition (no time-stepping error).

Drivers
  single     : adaptive single-rate (trapezoid or TR-BDF2), per-row LTE test
  mr-lte     : slab multirate, fast set = rows failing the macro LTE (+ event scope),
               latent rows represented by the macro step's Hermite interpolant, no audit
               (the ESpice driver's acceptance rule, without its slow re-solve)
  mr-audit   : + interface charge-defect audit, promotion on the fly   (B5 iv)
  mr-audit+c : + the accumulated charge defect of surviving interface rows is applied
               at the slab end (the repair)

Work unit: "unknown-solves" = (unknowns in the solved set) x (linear solves), rejected
attempts included.  usage: s1_multirate.py <ladder|twoscale> <trap|trbdf2>
"""
import sys, time
import numpy as np
from scipy.linalg import solve_banded

GAM = 2.0 - np.sqrt(2.0)
KG = (-3 * GAM**2 + 4 * GAM - 2) / (12 * (2 - GAM))


def bands_of(M):
    n = M.shape[0]
    ab = np.zeros((5, n))
    for k in range(-2, 3):
        d = np.diagonal(M, k)
        if k >= 0:
            ab[2 - k, k:] = d
        else:
            ab[2 - k, :n + k] = d
    return ab


class Ckt:
    def __init__(s, c, G, srcs, tend):
        # srcs: list of dict(node, g, tt, vv, scoped)
        s.n = len(c); s.c = c; s.G = G; s.srcs = srcs; s.tend = tend
        cs = {0.0, tend}
        for q in srcs:
            cs.update(float(t) for t in q['tt'] if 0 < t < tend)
        s.corners = np.array(sorted(cs))
        s.adj = G != 0
        np.fill_diagonal(s.adj, False)
        s.ab = bands_of(G)
        s.cache = {}
        assert np.abs(np.triu(G, 3)).max() == 0

    def b(s, t):
        out = np.zeros(s.n)
        for q in s.srcs:
            out[q['node']] += q['g'] * np.interp(t, q['tt'], q['vv'])
        return out

    def bands(s, S):
        if S is None:
            return s.ab
        key = S.tobytes()
        ab = s.cache.get(key)
        if ab is None:
            ab = bands_of(s.G[np.ix_(S, S)])
            if len(s.cache) > 4000:
                s.cache.clear()
            s.cache[key] = ab
        return ab


class Exact:
    def __init__(s, ck):
        ci = 1 / np.sqrt(ck.c)
        lam, V = np.linalg.eigh(ci[:, None] * ck.G * ci[None, :])
        assert lam.min() > 0
        s.lam, s.V, s.ci, s.ck, s.tc = lam, V, ci, ck, ck.corners
        x0 = np.linalg.solve(ck.G, ck.b(0.0))
        z = V.T @ (x0 / ci)
        s.za = [z]
        for k in range(len(s.tc) - 1):
            z = s._prop(z, s.tc[k], s.tc[k + 1] - s.tc[k], s.tc[k + 1])
            s.za.append(z)
        s.x0 = x0

    def _beta(s, t):
        return s.V.T @ (s.ci * s.ck.b(t))

    def _prop(s, z, ta, ds, tseg_end):
        if ds <= 0:
            return z
        b0 = s._beta(ta)
        b1 = (s._beta(tseg_end) - b0) / (tseg_end - ta)
        a = s.lam * ds
        e = np.exp(-a)
        p1 = -np.expm1(-a) / s.lam
        p2 = np.where(a < 1e-3, ds * ds * (0.5 - a / 6 + a * a / 24), (ds - p1) / s.lam)
        return e * z + b0 * p1 + b1 * p2

    def at(s, t):
        k = min(max(np.searchsorted(s.tc, t, side='right') - 1, 0), len(s.tc) - 2)
        z = s._prop(s.za[k], s.tc[k], t - s.tc[k], s.tc[k + 1])
        return s.ci * (s.V @ z)


class Cnt:
    def __init__(s):
        s.us = 0; s.steps = 0; s.rej = 0; s.sub = 0; s.frej = 0; s.promo = 0
        s.slabs_ref = 0; s.fsum = 0.0; s.err = 0.0; s.errnode = -1; s.errt = 0.0; s.fmax = 0


def step(ck, method, S, ta, h, x0, xd0, ext, hist):
    """one step of `method` on index set S (None = all). ext(t): full vector, zero on S."""
    c = ck.c if S is None else ck.c[S]
    ab0 = ck.bands(S)

    def r(t):
        bb = ck.b(t)
        if S is None:
            return bb
        return bb[S] - ck.G[S] @ ext(t)

    def solve(a, rhs):
        ab = ab0.copy(); ab[2] += a * c
        return solve_banded((2, 2), ab, rhs)

    if method == 'trap':
        a = 2 / h
        x1 = solve(a, a * c * x0 + c * xd0 + r(ta + h))
        xd1 = a * (x1 - x0) - xd0
        tp, xdp = hist
        hp = ta - tp
        ddd = 2 * ((xd1 - xd0) / h - (xd0 - xdp) / hp) / (h + hp)
        return x1, xd1, h**3 / 12 * ddd, 1
    a = 2 / (GAM * h)
    xg = solve(a, a * c * x0 + c * xd0 + r(ta + GAM * h))
    xdg = a * (xg - x0) - xd0
    x1 = solve(a, c / h * (xg / (GAM * (1 - GAM)) - x0 * (1 - GAM) / GAM) + r(ta + h))
    xd1 = ((2 - GAM) / (1 - GAM) * x1 - xg / (GAM * (1 - GAM)) + (1 - GAM) / GAM * x0) / h
    lte = 2 * KG * h * (xd0 / GAM - xdg / (GAM * (1 - GAM)) + xd1 / (1 - GAM))
    return x1, xd1, lte, 2


class Hermite:
    def __init__(s, t0, H, x0, xd0, x1, xd1):
        s.t0, s.H, s.x0, s.xd0, s.x1, s.xd1 = t0, H, x0, xd0, x1, xd1

    def val(s, t):
        u = (t - s.t0) / s.H
        return ((2 * u**3 - 3 * u**2 + 1) * s.x0 + (u**3 - 2 * u**2 + u) * s.H * s.xd0
                + (-2 * u**3 + 3 * u**2) * s.x1 + (u**3 - u**2) * s.H * s.xd1)

    def der(s, t):
        u = (t - s.t0) / s.H
        return ((6 * u**2 - 6 * u) * (s.x0 - s.x1) / s.H + (3 * u**2 - 4 * u + 1) * s.xd0
                + (3 * u**2 - 2 * u) * s.xd1)


def ctrl(r, lo=0.2):
    return 2.0 if r <= 0 else min(2.0, max(lo, 0.9 * r ** (-1.0 / 3.0)))


def next_after(arr, t):
    k = np.searchsorted(arr, t * (1 + 1e-12) + 1e-18, side='right')
    return arr[k] if k < len(arr) else np.inf


def track(cnt, ex, t, x, idx=None):
    e = np.abs(x - ex.at(t)) if idx is None else np.abs(x - ex.at(t)[idx])
    k = int(np.argmax(e))
    if e[k] > cnt.err:
        cnt.err = float(e[k]); cnt.errnode = int(k if idx is None else idx[k]); cnt.errt = t


def single(ck, ex, method, rt, at):
    n = ck.n; cnt = Cnt(); t = 0.0; x = ex.x0.copy(); xd = np.zeros(n)
    tp = np.full(n, -1e-12); xdp = xd.copy(); h = 1e-13
    while t < ck.tend * (1 - 1e-12):
        h = min(h, next_after(ck.corners, t) - t)
        x1, xd1, lte, ns = step(ck, method, None, t, h, x, xd, None, (tp, xdp))
        cnt.us += n * ns
        r = np.max(np.abs(lte) / (rt * np.maximum(np.abs(x), np.abs(x1)) + at))
        if r <= 1:
            tp = np.full(n, t); xdp = xd; t += h; x = x1; xd = xd1; cnt.steps += 1
            track(cnt, ex, t, x)
        else:
            cnt.rej += 1
        h *= ctrl(r)
    return cnt


def multirate(ck, ex, method, rt, at, audit, corr, cap=64.0):
    n = ck.n; c = ck.c; G = ck.G; cnt = Cnt(); t = 0.0
    x = ex.x0.copy(); xd = np.zeros(n); tp = np.full(n, -1e-12); xdp = xd.copy()
    H = 1e-13; hf = None; Qg = np.zeros(n)
    slow_c = np.array(sorted({0.0, ck.tend} | {float(u) for q in ck.srcs if not q['scoped'] for u in q['tt'] if 0 < u < ck.tend}))
    while t < ck.tend * (1 - 1e-12):
        H = min(H, next_after(slow_c, t) - t)
        x1m, xd1m, lte, ns = step(ck, method, None, t, H, x, xd, None, (tp, xdp))
        cnt.us += n * ns
        ratio = np.abs(lte) / (rt * np.maximum(np.abs(x), np.abs(x1m)) + at)
        inF = ratio > 1
        for q in ck.srcs:                      # event scope (A10): a corner strictly inside the slab
            if q['scoped']:
                tc = next_after(q['tt'], t)
                if tc < (t + H) * (1 - 1e-12):
                    inF[q['node']] = True
        if not inF.any():
            tp = np.full(n, t); xdp = xd; t += H; x = x1m; xd = xd1m; cnt.steps += 1
            track(cnt, ex, t, x); H *= ctrl(ratio.max()); continue
        if inF.sum() > n / 2:                  # Savcenco Lemma 3.1 with r = 1: single-rate regime
            cnt.rej += 1; H *= min(0.5, ctrl(ratio.max())); continue
        cnt.slabs_ref += 1
        dense = Hermite(t, H, x, xd, x1m, xd1m)
        xf = x.copy(); xdf = xd.copy(); tpf = tp.copy(); xdpf = xdp.copy()
        Q = np.zeros(n); isI = np.zeros(n, bool); dprev = np.zeros(n)

        def defect(rows, tt, y):
            return c[rows] * dense.der(tt)[rows] + G[rows] @ y - ck.b(tt)[rows]

        def grow_interface(tnow, ynow):
            new = ck.adj[:, inF].any(axis=1) & ~inF & ~isI
            rows = np.flatnonzero(new)
            if len(rows) and tnow > t:        # pre-history: Simpson on the macro interpolant
                tm = 0.5 * (t + tnow)
                d0 = defect(rows, t, dense.val(t)); dm = defect(rows, tm, dense.val(tm))
                d1 = defect(rows, tnow, dense.val(tnow))
                Q[rows] = (tnow - t) / 6 * (d0 + 4 * dm + d1)
            if len(rows):
                if corr == 'carry':
                    Q[rows] += Qg[rows]
                dprev[rows] = defect(rows, tnow, ynow)
            isI[rows] = True

        grow_interface(t, x)
        tau = t; h = min(hf if hf else H / 8, H); hmin = H; promoted = False; k = 0
        tslab = t + H
        while tau < tslab * (1 - 1e-13):
            S = np.flatnonzero(inF)
            hc = tslab - tau
            for q in ck.srcs:
                if inF[q['node']]:
                    hc = min(hc, next_after(q['tt'], tau) - tau)
            h = min(h, hc)

            def ext(tt, S=S):
                y = dense.val(tt); y[S] = 0.0; return y
            x1, xd1, l, ns = step(ck, method, S, tau, h, xf[S], xdf[S], ext, (tpf[S], xdpf[S]))
            cnt.us += len(S) * ns
            r = np.max(np.abs(l) / (rt * np.maximum(np.abs(xf[S]), np.abs(x1)) + at))
            if r > 1:
                cnt.frej += 1; h *= ctrl(r); continue
            tpf[S] = tau; xdpf[S] = xdf[S]; xf[S] = x1; xdf[S] = xd1; tau += h
            cnt.sub += 1; hmin = min(hmin, h); k += 1
            cnt.fsum += len(S) * h
            cnt.fmax = max(cnt.fmax, len(S))
            if k % 8 == 0:
                track(cnt, ex, tau, x1, S)
            y = dense.val(tau); y[S] = x1
            I = np.flatnonzero(isI)
            if len(I):
                d = defect(I, tau, y)
                Q[I] += 0.5 * h * (d + dprev[I]); dprev[I] = d
                if audit:
                    trip = I[np.abs(Q[I]) / c[I] > rt * np.abs(y[I]) + at]
                    if len(trip):
                        inF[trip] = True; isI[trip] = False; promoted = True
                        xf[trip] = y[trip] - Q[trip] / c[trip]; y[trip] = xf[trip]
                        xdf[trip] = (ck.b(tau)[trip] - G[trip] @ y) / c[trip]
                        tpf[trip] = tau - h; xdpf[trip] = dense.der(tau - h)[trip]
                        cnt.promo += len(trip)
                        grow_interface(tau, y)
                        h *= 0.5
            hf = h
            h *= ctrl(r)
        xn = x1m.copy(); S = np.flatnonzero(inF); xn[S] = xf[S]
        if corr is True:
            I = np.flatnonzero(isI); xn[I] -= Q[I] / c[I]
        elif corr == 'carry':
            Qg[S] = 0.0; I = np.flatnonzero(isI); Qg[I] = Q[I]
        tp2 = np.full(n, t); xdp2 = xd.copy(); tp2[S] = tpf[S]; xdp2[S] = xdpf[S]
        t = tslab; x = xn; xd = (ck.b(t) - G @ x) / c; tp, xdp = tp2, xdp2
        cnt.steps += 1
        track(cnt, ex, t, x)
        lat = ~inF
        fac = ctrl(ratio[lat].max(), 0.3) if lat.any() else 1.0
        if promoted:
            fac = min(fac, 1.0)
        H = min(H * fac, cap * hmin)
    return cnt


def clock(t0, period, edge, tend, amp=1.0):
    tt = [0.0]; vv = [0.0]; t = t0
    while t < tend:
        tt += [t, t + edge, t + period / 2, t + period / 2 + edge]; vv += [0, amp, amp, 0]; t += period
    return np.array(tt), np.array(vv)


def make_ladder():
    """400-section RC ladder (R = 1 kOhm, C = 10 fF, 10 ps per section), driven at node 0 by a
    slow pulse; a fast node (5 fF, 1 kOhm to a 10 GHz clock) hangs on ladder section 300 through 20 kOhm."""
    nl = 400; kf = 300; n = nl + 1; g = 1e-3; tend = 40e-9
    pos = list(range(0, kf + 1)) + list(range(kf + 2, n))      # ladder node j -> index pos[j]; fast node = kf+1
    fi = kf + 1
    c = np.full(n, 10e-15); c[fi] = 5e-15
    G = np.zeros((n, n))
    def link(a, b_, gg):
        G[a, a] += gg; G[b_, b_] += gg; G[a, b_] -= gg; G[b_, a] -= gg
    for j in range(nl - 1):
        link(pos[j], pos[j + 1], g)
    G[pos[0], pos[0]] += g                       # slow source through 1 kOhm
    G[pos[nl - 1], pos[nl - 1]] += 1e-6          # 1 MOhm leak at the far end
    link(fi, pos[kf], 1 / 20e3)
    G[fi, fi] += g
    slow = dict(node=pos[0], g=g, tt=np.array([0, 0.2e-9, 1.2e-9, 20e-9, 21e-9, 1.0]), vv=np.array([0, 0, 1.0, 1.0, 0, 0]), scoped=False)
    tt, vv = clock(0.1e-9, 100e-12, 10e-12, tend)
    fast = dict(node=fi, g=g, tt=tt, vv=vv, scoped=True)
    return Ckt(c, G, [slow, fast], tend), fi


def make_twoscale():
    """1 fast cell (5 fF, 1 kOhm to a 10 GHz clock) + 400 slow cells (1 pF, 10-20 kOhm to a slow
    source, 100 kOhm chain); the fast cell couples to slow cell 1 through 20 kOhm."""
    ns = 400; n = ns + 1; tend = 40e-9
    c = np.full(n, 1e-12); c[0] = 5e-15
    G = np.zeros((n, n))
    def link(a, b_, gg):
        G[a, a] += gg; G[b_, b_] += gg; G[a, b_] -= gg; G[b_, a] -= gg
    G[0, 0] += 1e-3
    link(0, 1, 1 / 20e3)
    gs = 1 / (10e3 * (1 + np.arange(ns) / ns))
    srcs = []
    tts = np.array([0, 1e-9, 3e-9, 20e-9, 22e-9, 1.0]); vvs = np.array([0, 0, 1.0, 1.0, 0.2, 0.2])
    for i in range(ns):
        G[1 + i, 1 + i] += gs[i]
        srcs.append(dict(node=1 + i, g=gs[i], tt=tts, vv=vvs, scoped=False))
        if i + 1 < ns:
            link(1 + i, 2 + i, 1e-5)
    tt, vv = clock(0.1e-9, 100e-12, 10e-12, tend)
    srcs.append(dict(node=0, g=1e-3, tt=tt, vv=vv, scoped=True))
    ck = Ckt(c, G, srcs, tend)
    # one slow source drives all cells: fold into one vector source for speed
    gvec = np.zeros(n); gvec[1:] = gs
    def b(t, ck=ck, gvec=gvec, tts=tts, vvs=vvs, tt=tt, vv=vv):
        out = gvec * np.interp(t, tts, vvs); out[0] = 1e-3 * np.interp(t, tt, vv); return out
    ck.b = b
    return ck, 0


def make_front():
    """ESpice's failing shape: a 400-section RC ladder, 1 ps per section, driven at one end by a
    20 ps edge; no persistent fast node, the fast set is the travelling diffusion front."""
    n = 400; g = 1e-3; tend = 12e-9
    c = np.full(n, 1e-15); G = np.zeros((n, n))
    for j in range(n - 1):
        G[j, j] += g; G[j + 1, j + 1] += g; G[j, j + 1] -= g; G[j + 1, j] -= g
    G[0, 0] += g; G[n - 1, n - 1] += 1e-6
    src = dict(node=0, g=g, tt=np.array([0, 0.1e-9, 0.12e-9, 1.0]), vv=np.array([0, 0, 1.0, 1.0]), scoped=False)
    return Ckt(c, G, [src], tend), 0


if __name__ == '__main__':
    which = sys.argv[1]; method = sys.argv[2]
    rt = float(sys.argv[3]) if len(sys.argv) > 3 else 1e-3
    at = float(sys.argv[4]) if len(sys.argv) > 4 else 1e-4
    ck, fi = {'ladder': make_ladder, 'twoscale': make_twoscale, 'front': make_front}[which]()
    cap = float(sys.argv[5]) if len(sys.argv) > 5 else 64.0
    t0 = time.process_time(); ex = Exact(ck)
    print(f"# {which} cap={cap} n={ck.n} method={method} reltol={rt} abstol={at} tend={ck.tend}  (exact reference built in {time.process_time()-t0:.2f}s)")
    print("driver        steps  rej   substeps frej  promo  unknown-solves  saving  meanF%  maxF  max_err(V)   node  t(ns)   err/single  cpu(s)")
    t0 = time.process_time(); s = single(ck, ex, method, rt, at); cpu = time.process_time() - t0
    print(f"single      {s.steps:6d} {s.rej:4d} {0:9d} {0:5d} {0:5d} {s.us:14d} {1.0:7.2f} {100.0:6.1f} {ck.n:5d}  {s.err:.3e} {s.errnode:5d} {s.errt*1e9:7.3f} {1.0:9.2f} {cpu:7.1f}")
    for name, audit, corr in [('mr-lte', False, False), ('mr-audit', True, False), ('mr-audit+c', True, True), ('mr-lte+c', False, True), ('mr-audit+k', True, 'carry')]:
        t0 = time.process_time(); m = multirate(ck, ex, method, rt, at, audit, corr, cap); cpu = time.process_time() - t0
        print(f"{name:11s} {m.steps:6d} {m.rej:4d} {m.sub:9d} {m.frej:5d} {m.promo:5d} {m.us:14d} {s.us/m.us:7.2f} {100*m.fsum/ck.tend/ck.n:6.2f} {m.fmax:5d}  {m.err:.3e} {m.errnode:5d} {m.errt*1e9:7.3f} {m.err/s.err:9.2f} {cpu:7.1f}")
