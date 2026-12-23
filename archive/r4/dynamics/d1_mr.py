#!/usr/bin/env python3
"""d1_mr.py -- round 4, lane `dynamics`: S1 multirate rebuilt on nonlinear charge-storing MOSFET circuits.

Run:  python3 -I d1_mr.py <circuit> [variant ...]
Integrator: trapezoid in charge form, per-row third-divided-difference LTE (bench.py's rule), full Newton.
Drivers
  single : one step for every row
  mr     : slab multirate.  Compound macro step of all rows; fast set F = rows failing the macro LTE
           + rows in the scope of a local source corner inside the slab + (sticky) rows kept from the
           last slab; F re-integrated with its own LTE on a sub-system; every other row is its
           macro interpolant.  A per-row ledger estimates each non-F row's deviation `delta` and
           promotes the row on the fly when |delta| exceeds its LTE tolerance.
  audit = 'eval' : round 3's S1 port: complete KCL defect of every interface row, evaluated with the
                   neighbours' actual values at each fine substep (extra device evaluations)
  audit = 'free' : D1: the ledger is assembled from the fast devices' own stamps on non-fast rows
                   (deviation from the macro trapezoid's linear-in-time base); no extra evaluation
  leaky          : D1: delta obeys c delta' + g delta = -defect (row's own diagonal), not delta = -Q/c
  hub = 'shadow' : D2: high-degree rows (supply rails) are never promoted; they follow their own
                   linearised scalar ledger and their deviation is replayed into neighbours
Work units: unknown-solves = unknowns x linear solves; device evaluations = instances evaluated
(Ef with derivatives, Ev values only), rejected attempts included.
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, scipy.sparse as sp
import bench
from bench import Ckt, mos_eval, VDD, pulse

VNTOL = float(os.environ.get('VNTOL', 1e-6)); TRTOL = 7.0     # VNTOL=1e-4 is round 3's absolute tolerance
HERE = os.path.dirname(os.path.abspath(__file__))


class Eng:
    def __init__(s, c, rt):
        s.c = c; N = s.N = c.N; M = s.M = c.M; s.NK = c.NK; s.rt = rt
        T = c.T; rows = T.ravel(); devs = np.tile(np.arange(M), 4); m = rows < N
        A = sp.csr_matrix((np.ones(m.sum()), (rows[m], devs[m])), shape=(N, M)); A.sum_duplicates()
        s.rp = A.indptr; s.ri = A.indices
        s.adj = sp.csc_matrix((np.ones(c.nnz), c.ind, c.ptr), shape=(N, N)).tocsr()
        s.deg = np.diff(s.adj.indptr) - 1
        s.hubs = np.flatnonzero(s.deg > max(16, N // 6))
        s.cache = {}; s.cnt = dict(Ef=0, Ev=0, us=0, itm=0, itf=0, nsub=0, rep=0)
        Glc = c.Gl.tocsc(); Clc = c.Cl.tocsc(); s.scope = []; s.corners = []; s.local = []
        for k in range(c.K):
            dv = np.flatnonzero((T == N + k).any(0)); r = np.unique(T[:, dv]); r = r[r < N]
            r = np.unique(np.concatenate([r, Glc.indices[Glc.indptr[N + k]:Glc.indptr[N + k + 1]], Clc.indices[Clc.indptr[N + k]:Clc.indptr[N + k + 1]]])).astype(int)
            tt = c.pw.t[k]; cor = np.zeros(0) if (callable(c.pw.v[k]) or len(tt) < 2) else np.unique(tt[tt > 0])
            s.scope.append(r); s.corners.append(cor); s.local.append(len(cor) > 0 and len(r) <= max(8, N // 8))

    def devs_of(s, rows):
        if len(rows) == 0: return np.zeros(0, int)
        return np.unique(np.concatenate([s.ri[s.rp[r]:s.rp[r + 1]] for r in rows]))

    def dev(s, vf, D, deriv):
        c = s.c
        if D is None: T = c.T; typ = c.typ; kp, W, L = c.kp, c.W, c.L
        else: T = c.T[:, D]; typ = c.typ[D]; kp, W, L = c.kp[D], c.W[D], c.L[D]
        v4 = vf[T]; vb = v4[3]
        ids, g, Q, C = mos_eval(typ * (v4[0] - vb), typ * (v4[1] - vb), typ * (v4[2] - vb), kp, W, L, deriv)
        n = T.shape[1]; s.cnt['Ef' if deriv else 'Ev'] += n
        Q4 = np.empty((4, n)); Q4[:3] = typ * np.array(Q); Q4[3] = -Q4[:3].sum(0)
        return T, typ * ids, Q4, (np.array(g) if deriv else None), (np.array(C) if deriv else None)

    def rowsFQ(s, vf, T, idr, Q4):
        N, NK = s.N, s.NK
        F = (np.bincount(T[1], idr, NK) - np.bincount(T[2], idr, NK))[:N] + s.c.Gl @ vf + 1e-12 * vf[:N]
        Q = np.bincount(T.ravel(), Q4.ravel(), NK)[:N] + s.c.Cl @ vf
        return F, Q

    def full(s, x, vk, deriv=True):
        c = s.c; vf = np.concatenate([x, vk]); T, idr, Q4, g, C = s.dev(vf, None, deriv)
        F, Q = s.rowsFQ(vf, T, idr, Q4)
        if not deriv: return F, Q, None, None, (idr, Q4, None, None)
        M = s.M; g4 = np.empty((2, 4, M)); g4[0, :3] = g; g4[0, 3] = -g.sum(0); g4[1] = -g4[0]
        Gd = np.bincount(c.pG, g4.ravel()[c.kG], c.nnz) + c.GlD; Gd[c.pD] += 1e-12
        C4 = np.empty((4, 4, M)); C4[:3, :3] = C; C4[:3, 3] = -C4[:3, :3].sum(1); C4[3] = -C4[:3].sum(0)
        Cd = np.bincount(c.pC, C4.ravel()[c.kC], c.nnz) + c.ClD
        return F, Q, Gd, Cd, (idr, Q4, g, C)

    def newton_full(s, xg, vk, a, Qp, iqp, itmax=40, hold=None):
        x = xg.copy(); c = s.c; rt = s.rt; nfree = s.N
        if hold is not None and hold.any():
            hm = hold[c.ind] | np.repeat(hold, np.diff(c.ptr)); nfree = s.N - int(hold.sum())
        else: hold = None
        for k in range(1, itmax + 1):
            F, Q, Gd, Cd, pd = s.full(x, vk, True); R = F + a * (Q - Qp) - iqp
            J = Gd + a * Cd
            if hold is not None: J[hm] = 0.0; J[c.pD[hold]] = 1.0; R[hold] = 0.0
            try: d = -c.lu(J).solve(R)
            except RuntimeError: return None
            s.cnt['us'] += nfree; s.cnt['itm'] += 1
            if not np.all(np.isfinite(d)): return None
            lim = np.abs(d).max() > 0.6; d = np.clip(d, -0.6, 0.6); xn = x + d
            if not lim and k >= 2 and np.all(np.abs(d) <= rt * np.maximum(np.abs(x), np.abs(xn)) + VNTOL):
                return x, Q, F, Gd[c.pD], Cd[c.pD], pd
            x = xn
        return None

    def sub(s, S):
        key = S.tobytes(); e = s.cache.get(key)
        if e is None:
            c = s.c; n = len(S); D = s.devs_of(S); nD = len(D)
            loc = np.full(s.NK, -1); loc[S] = np.arange(n); lr = loc[c.T[:, D]]
            rG = np.broadcast_to(lr[1:3][:, None, :], (2, 4, nD)).ravel(); cG = np.broadcast_to(lr[None, :, :], (2, 4, nD)).ravel()
            mG = (rG >= 0) & (cG >= 0); iG = rG[mG] * n + cG[mG]
            rC = np.broadcast_to(lr[:, None, :], (4, 4, nD)).ravel(); cC = np.broadcast_to(lr[None, :, :], (4, 4, nD)).ravel()
            mC = (rC >= 0) & (cC >= 0); iC = rC[mC] * n + cC[mC]
            GlS = c.Gl[S][:, S].toarray() + 1e-12 * np.eye(n); ClS = c.Cl[S][:, S].toarray()
            I = np.setdiff1d(np.unique(s.adj[S].indices), S); DI = np.setdiff1d(s.devs_of(I), D)
            e = (D, mG, iG, mC, iC, GlS, ClS, I, DI)
            if len(s.cache) > 2000: s.cache.clear()
            s.cache[key] = e; s.cnt['nsub'] += 1
        return e

    def newton_sub(s, S, e, vf, a, Qp, iqp, itmax=30):
        """solves rows S at the state in vf (other rows fixed); vf[S] holds the guess and the answer"""
        D, mG, iG, mC, iC, GlS, ClS = e[:7]; n = len(S); nD = len(D); rt = s.rt
        for k in range(1, itmax + 1):
            T, idr, Q4, g, C = s.dev(vf, D, True); F, Q = s.rowsFQ(vf, T, idr, Q4)
            R = F[S] + a * (Q[S] - Qp) - iqp
            g4 = np.empty((2, 4, nD)); g4[0, :3] = g; g4[0, 3] = -g.sum(0); g4[1] = -g4[0]
            C4 = np.empty((4, 4, nD)); C4[:3, :3] = C; C4[:3, 3] = -C4[:3, :3].sum(1); C4[3] = -C4[:3].sum(0)
            J = (np.bincount(iG, g4.ravel()[mG], n * n) + a * np.bincount(iC, C4.ravel()[mC], n * n)).reshape(n, n) + GlS + a * ClS
            try: d = -np.linalg.solve(J, R)
            except np.linalg.LinAlgError: return None
            s.cnt['us'] += n; s.cnt['itf'] += 1
            if not np.all(np.isfinite(d)): return None
            lim = np.abs(d).max() > 0.6; d = np.clip(d, -0.6, 0.6); xo = vf[S]; xn = xo + d
            if not lim and k >= 2 and np.all(np.abs(d) <= rt * np.maximum(np.abs(xo), np.abs(xn)) + VNTOL):
                return xo, Q, F, (T, idr, Q4)
            vf[S] = xn
        return None


def lte_ratio(tp, xp, nh, tn, xn, rt):
    T0, T1, T2 = tp[:, 0], tp[:, 1], tp[:, 2]; X0, X1, X2 = xp[:, 0], xp[:, 1], xp[:, 2]
    d1a = (X1 - X0) / (T1 - T0); d1b = (X2 - X1) / (T2 - T1); d1c = (xn - X2) / (tn - T2)
    dd3 = ((d1c - d1b) / (tn - T1) - (d1b - d1a) / (T2 - T0)) / (tn - T0)
    r = (tn - T2) ** 3 * np.abs(dd3) / 2 / (TRTOL * (rt * np.maximum(np.abs(xn), np.abs(X2)) + VNTOL))
    return np.where(nh >= 3, r, 0.0)


def grow(r): return 2.0 if r <= 1e-9 else min(2.0, 0.9 * r ** (-1 / 3))


class Hist:
    def __init__(s, x0):
        N = len(x0); s.tp = np.tile(np.array([-3e-12, -2e-12, 0.0]), (N, 1)); s.xp = np.tile(x0[:, None], (1, 3)); s.nh = np.full(N, 3)
    def push(s, rows, tn, xv):
        s.tp[rows, 0] = s.tp[rows, 1]; s.tp[rows, 1] = s.tp[rows, 2]; s.tp[rows, 2] = tn
        s.xp[rows, 0] = s.xp[rows, 1]; s.xp[rows, 1] = s.xp[rows, 2]; s.xp[rows, 2] = xv; s.nh[rows] = np.minimum(s.nh[rows] + 1, 3)


class Ref:
    def __init__(s, t, x): s.t = t; s.x = x
    def at(s, t, rows=None):
        k = int(np.searchsorted(s.t, t)) - 1; k = min(max(k, 0), len(s.t) - 2)
        j = k - 1 if (k + 2 >= len(s.t) or (k >= 1 and t - s.t[k - 1] < s.t[k + 2] - t)) else k
        j = min(max(j, 0), len(s.t) - 3); tt = s.t[j:j + 3]; xx = s.x[j:j + 3] if rows is None else s.x[j:j + 3][:, rows]
        sp_ = np.diff(tt)
        if sp_.max() > 8 * sp_.min():                      # uneven: linear in the bracketing pair
            u = (t - s.t[k]) / (s.t[k + 1] - s.t[k]); a = s.x[k] if rows is None else s.x[k][rows]; b = s.x[k + 1] if rows is None else s.x[k + 1][rows]
            return a + u * (b - a)
        w0 = (t - tt[1]) * (t - tt[2]) / ((tt[0] - tt[1]) * (tt[0] - tt[2])); w1 = (t - tt[0]) * (t - tt[2]) / ((tt[1] - tt[0]) * (tt[1] - tt[2])); w2 = (t - tt[0]) * (t - tt[1]) / ((tt[2] - tt[0]) * (tt[2] - tt[1]))
        return w0 * xx[0] + w1 * xx[1] + w2 * xx[2]


class Err:
    def __init__(s, ref, mask=None): s.ref = ref; s.e = 0.0; s.row = -1; s.t = 0.0; s.mask = mask
    def chk(s, t, x, rows=None):
        if s.ref is None: return
        d = np.abs(x - s.ref.at(t, rows))
        if s.mask is not None: d = d * (s.mask if rows is None else s.mask[rows])
        k = int(np.argmax(d))
        if d[k] > s.e: s.e = float(d[k]); s.row = int(k if rows is None else rows[k]); s.t = t


def next_after(arr, t):
    k = np.searchsorted(arr, t * (1 + 1e-12) + 1e-18, side='right')
    return arr[k] if k < len(arr) else np.inf


def single(c, x0, tstop, rt, ref=None, store=False, hmax=None):
    eng = Eng(c, rt); N = c.N; hmax = hmax or tstop / 10
    bps = np.unique(np.concatenate([q for q in eng.corners] + [np.array([tstop])])); bps = bps[bps <= tstop]
    t = 0.0; x = x0.copy(); F, Q, _, _, _ = eng.full(x, c.vk(0.0), False); eng.cnt['Ev'] = 0; iq = -F
    hs = Hist(x); H = 1e-13; er = Err(ref, getattr(c, 'emask', None)); st = dict(steps=0, rej=0, fail=0); ts = [0.0]; xs = [x.copy()]; pr = getattr(c, 'probe', None); pw = [(0.0, x[pr])] if pr is not None else []
    while t < tstop * (1 - 1e-12):
        H = min(H, hmax); nb = next_after(bps, t); hit = H >= (nb - t) * (1 - 1e-9)
        if hit: H = nb - t
        tn = nb if hit else t + H
        r = eng.newton_full(x, c.vk(tn), 2 / H, Q, iq)
        if r is None:
            st['fail'] += 1; H /= 4
            if H < 1e-19: raise RuntimeError('timestep too small')
            continue
        x1, Q1, F1 = r[:3]; ratio = lte_ratio(hs.tp, hs.xp, hs.nh, tn, x1, rt).max()
        if ratio > 1: st['rej'] += 1; H *= max(0.25, 0.9 * ratio ** (-1 / 3)); continue
        hs.push(slice(None), tn, x1); x = x1; Q = Q1; iq = -F1; t = tn; st['steps'] += 1; er.chk(t, x)
        if pr is not None: pw.append((t, x[pr]))
        if store: ts.append(t); xs.append(x.copy())
        H *= grow(ratio)
        if hit:
            for k in range(c.K):
                if len(eng.corners[k]) and np.any(np.abs(eng.corners[k] - t) < 1e-18): hs.nh[eng.scope[k]] = 1
            H = min(H, 2e-12)
    out = dict(st, **eng.cnt, err=er.e, erow=er.row, et=er.t, promo=0, demo=0, sub=0, fmean=100.0, fmax=N, frej=0, pw=np.array(pw))
    if store: out['ref'] = Ref(np.array(ts), np.array(xs))
    return out


def multirate(c, x0, tstop, rt, ref=None, audit='free', leaky=True, corr='carry', cap=1024.0, kappa=1 / 7, sticky=True, hub='none', hmax=None, macro='compound', redo=True, dlin=0.0, vabs=1e-4):   # vabs only matters when VNTOL is below it
    eng = Eng(c, rt); N, NK, M = c.N, c.NK, c.M; hmax = hmax or tstop / 10; cnt = eng.cnt
    gl = [eng.corners[k] for k in range(c.K) if len(eng.corners[k]) and not eng.local[k]]
    gbp = np.unique(np.concatenate(gl + [np.array([tstop])])); gbp = gbp[gbp <= tstop]
    loc = [k for k in range(c.K) if eng.local[k]]
    hubmask = np.zeros(N, bool)
    if hub == 'shadow': hubmask[eng.hubs] = True
    hubdev = {h: eng.devs_of([h]) for h in eng.hubs} if hub == 'shadow' else {}
    t = 0.0; x = x0.copy(); F, Q, _, _, pdc = eng.full(x, c.vk(0.0), True); cnt['Ef'] = 0; iq = -F
    F0_, Q0_, Gd0, Cd0, _ = eng.full(x, c.vk(0.0), True); cnt['Ef'] = 0
    gdc = Gd0[c.pD].copy(); cdc = Cd0[c.pD].copy()
    pr = getattr(c, 'probe', None); pw = [(0.0, x[pr])] if pr is not None else []
    hs = Hist(x); H = 1e-13; er = Err(ref, getattr(c, 'emask', None)); hf = None; keep = np.zeros(N, bool); dcarry = np.zeros(N)
    st = dict(steps=0, rej=0, fail=0, sub=0, frej=0, promo=0, demo=0, refined=0, fsum=0.0, fmax=0, ffail=0, redo=0)
    tolr = lambda xa: np.maximum(kappa * TRTOL * (rt * np.abs(xa) + VNTOL), max(dlin, vabs));   # vabs: absolute floor of the promotion test (round 3 used 1e-4 V)
    dbg = int(os.environ.get('DBGROW', -1))
    while t < tstop * (1 - 1e-12):
        H = min(H, hmax); nb = next_after(gbp, t); hit = H >= (nb - t) * (1 - 1e-9)
        if hit: H = nb - t
        tsl = nb if hit else t + H; vk1 = c.vk(tsl)
        hold = None
        if macro == 'hold':                                   # D3: rows known to be fast are not solved in the macro step
            hold = keep.copy()
            for k in loc:
                if next_after(eng.corners[k], t) < tsl * (1 - 1e-12): hold[eng.scope[k]] = True
            hold &= ~hubmask
        r = eng.newton_full(x, vk1, 2 / H, Q, iq, hold=hold)
        if r is None:
            st['fail'] += 1; H /= 4
            if H < 1e-19: raise RuntimeError('timestep too small')
            continue
        x1m, Q1m, F1m, gd1, cd1, pd1 = r
        ratio = lte_ratio(hs.tp, hs.xp, hs.nh, tsl, x1m, rt)
        inF = ratio > 1; scoped = False
        for k in loc:
            tc = next_after(eng.corners[k], t)
            if tc < tsl * (1 - 1e-12): inF[eng.scope[k]] = True; scoped = True
        if sticky: inF |= keep
        inF &= ~hubmask
        latr = ratio[~inF & ~hubmask]; rlat = latr.max() if len(latr) else 0.0

        def accept_plain():
            nonlocal x, Q, iq, t, pdc, gdc, cdc, H, keep, dcarry
            hs.push(slice(None), tsl, x1m); x = x1m; Q = Q1m; iq = -F1m; t = tsl; pdc = pd1; gdc = gd1; cdc = cd1
            st['steps'] += 1; er.chk(t, x); keep = np.zeros(N, bool)
            if pr is not None: pw.append((t, x[pr]))
        if not inF.any():
            accept_plain(); H *= grow(ratio.max())
        elif inF.sum() > N / 2:
            if ratio.max() <= 1 and not scoped: accept_plain(); H *= grow(ratio.max())
            else: st['rej'] += 1; H *= max(0.25, min(0.5, 0.9 * max(ratio.max(), 1e-9) ** (-1 / 3)))
            continue
        else:
            # ---------------------------------------------------------------- refined slab
            st['refined'] += 1; x0s = x; Hs = H; t0s = t
            tp1 = hs.tp[:, 1].copy(); xp1 = hs.xp[:, 1].copy(); m1 = (x1m - x0s) / Hs
            q2 = (m1 - (x0s - xp1) / (t - tp1)) / (tsl - tp1)
            q2[(hs.nh < 2) | (np.abs(q2) * Hs * Hs / 4 > 0.5 * np.abs(x1m - x0s) + 10 * tolr(x0s) / kappa)] = 0.0
            xi = lambda tt: x0s + m1 * (tt - t) + q2 * (tt - t) * (tt - tsl)
            vfb0 = np.concatenate([x0s, c.vk(t)]); vfb1 = np.concatenate([x1m, vk1])
            cdi = np.maximum(np.minimum(cdc, cd1), 1e-18); gdi = np.maximum(np.minimum(gdc, gd1), 0.0)
            S = np.flatnonzero(inF); inS = inF.copy(); xf = x.copy(); Qf = Q.copy(); iqf = iq.copy()
            delta = dcarry.copy(); delta[S] = 0; Iint = np.zeros(N); Ipr = np.zeros(N); wpr = np.zeros(N)
            isI = np.zeros(N, bool); Qref = np.zeros(N); proj = np.zeros(N); tv = np.zeros(N); xst = x.copy(); pnow = np.zeros(N, bool)
            tau = t; h = min(hf if hf else Hs / 8, Hs); hmin = Hs; promoted = False; last = None; ns0 = st['sub']
            if audit == 'eval':                                   # initial complete rows of the interface
                e = eng.sub(S); vf = np.concatenate([x0s, c.vk(t)]); DD = np.concatenate([e[0], e[8]])
                T_, i_, q_, _, _ = eng.dev(vf, DD, False); Fa, Qa = eng.rowsFQ(vf, T_, i_, q_)
                I = e[7]; isI[I] = True; Qref[I] = Qa[I]; Ipr[I] = Fa[I]
            while tau < tsl * (1 - 1e-13):
                hc = tsl - tau; land = -1
                for k in loc:
                    if inS[eng.scope[k]].any():
                        tc = next_after(eng.corners[k], tau)
                        if tc - tau < hc * (1 - 1e-9): hc = tc - tau; land = k
                if h >= hc * (1 - 1e-9): h = hc; tn = tau + hc if land >= 0 else tsl; lk = land
                else: tn = tau + h; lk = -1
                vf = np.concatenate([xi(tn), c.vk(tn)])
                if dlin > 0: vf[:N] += delta
                elif hub == 'shadow': vf[eng.hubs] += delta[eng.hubs]
                vf[S] = xf[S]; e = eng.sub(S); D = e[0]
                r = eng.newton_sub(S, e, vf, 2 / h, Qf[S], iqf[S])
                if r is None:
                    st['ffail'] += 1; h /= 4
                    if h < 1e-19: raise RuntimeError('fine timestep too small')
                    continue
                xs_, Qn, Fn, (T, idr, Q4) = r
                rfa = lte_ratio(hs.tp[S], hs.xp[S], hs.nh[S], tn, xs_, rt); rf = rfa.max()
                if rf > 1: st['frej'] += 1; h *= max(0.25, 0.9 * rf ** (-1 / 3)); continue
                sv = (hs.tp[S].copy(), hs.xp[S].copy(), hs.nh[S].copy(), xf[S].copy(), Qf[S].copy(), iqf[S].copy(), delta, Iint.copy(), Ipr.copy(), wpr, isI.copy(), Qref.copy(), proj[S].copy(), tv[S].copy(), tau, S)
                proj[S] = np.maximum(proj[S], rfa * (Hs / (tn - tau)) ** 3); tv[S] += np.abs(xs_ - xf[S])
                hs.push(S, tn, xs_); xf[S] = xs_; Qf[S] = Qn[S]; iqf[S] = -Fn[S]; hstep = tn - tau; tau = tn
                last = (D, idr, Q4)
                # ------------------------------------------------------------ ledger
                u = (tau - t) / Hs
                if audit == 'free':
                    dI = idr - ((1 - u) * pdc[0][D] + u * pd1[0][D]); dQ = Q4 - ((1 - u) * pdc[1][:, D] + u * pd1[1][:, D])
                    Irow = (np.bincount(T[1], dI, NK) - np.bincount(T[2], dI, NK))[:N]; Qrow = np.bincount(T.ravel(), dQ.ravel(), NK)[:N]
                    dv = np.zeros(NK); dv[S] = vf[S] - ((1 - u) * vfb0[S] + u * vfb1[S]); Irow += c.Gl @ dv; Qrow += c.Cl @ dv
                    if hub == 'shadow':
                        inD = np.zeros(M, bool); inD[D] = True
                        for hrow in eng.hubs:
                            Dl = hubdev[hrow][~inD[hubdev[hrow]]]; Tl = c.T[:, Dl]; ty = c.typ[Dl]; d4 = (Tl == hrow) * delta[hrow]
                            dvn = ty * (d4[:3] - d4[3]); di = ty * (pd1[2][:, Dl] * dvn).sum(0); dq3 = ty * np.einsum('abm,bm->am', pd1[3][:, :, Dl], dvn)
                            dq4 = np.concatenate([dq3, -dq3.sum(0)[None]]); cnt['rep'] += len(Dl)
                            Ir = (np.bincount(Tl[1], di, NK) - np.bincount(Tl[2], di, NK))[:N].astype(float); Qr = np.bincount(Tl.ravel(), dq4.ravel(), NK)[:N].astype(float)
                            dh = np.zeros(NK); dh[hrow] = delta[hrow]; Ir += c.Gl @ dh; Qr += c.Cl @ dh
                            Ir[eng.hubs] = 0; Qr[eng.hubs] = 0; Irow += Ir; Qrow += Qr
                    Iint += 0.5 * hstep * (Irow + Ipr); Ipr = Irow; w = (Qrow + Iint) / cdi
                else:
                    I = e[7]; DI = e[8]
                    if len(DI):
                        T2, i2, q2_, _, _ = eng.dev(vf, DI, False); Ta = np.concatenate([T, T2], 1); ia = np.concatenate([idr, i2]); qa = np.concatenate([Q4, q2_], 1)
                    else: Ta, ia, qa = T, idr, Q4
                    Fa, Qa = eng.rowsFQ(vf, Ta, ia, qa); new = I[~isI[I]]; old = I[isI[I]]
                    Iint[old] += 0.5 * hstep * (Fa[old] + Ipr[old]); Ipr[I] = Fa[I]; Qref[new] = Qa[new]; isI[new] = True
                    w = wpr.copy(); w[I] = (Qa[I] - Qref[I] + Iint[I]) / cdi[I]
                dw = w - wpr; wpr = w
                if leaky:
                    z = hstep * gdi / cdi; E = np.exp(-z); phi = np.where(z > 1e-8, (1 - E) / np.maximum(z, 1e-300), 1.0)
                    delta = delta * E - dw * phi
                else: delta = delta - dw
                delta[S] = 0
                yv = xi(tau); tl = tolr(yv); trip = np.flatnonzero(~inS & ~hubmask & (np.abs(delta) > tl))
                if len(trip) and redo and np.any(np.abs(delta[trip]) > 3 * tl[trip]) and hstep > 1e-16:
                    # the ledger overshot within one substep: undo it, promote at its start, repeat it
                    So = sv[15]; hs.tp[So] = sv[0]; hs.xp[So] = sv[1]; hs.nh[So] = sv[2]; xf[So] = sv[3]; Qf[So] = sv[4]; iqf[So] = sv[5]
                    delta = sv[6].copy(); Iint = sv[7]; Ipr = sv[8]; wpr = sv[9]; isI = sv[10]; Qref = sv[11]; proj[So] = sv[12]; tv[So] = sv[13]; tau = sv[14]
                    st['redo'] += 1; yv = xi(tau)
                else:
                    st['sub'] += 1; st['fsum'] += len(S) * hstep; st['fmax'] = max(st['fmax'], len(S)); hmin = min(hmin, hstep); er.chk(tau, xs_, S)
                    if pr is not None and inS[pr]: pw.append((tau, xs_[np.searchsorted(S, pr)]))
                if len(trip):
                    promoted = True; st['promo'] += len(trip); inS[trip] = True; xf[trip] = yv[trip] + delta[trip]; xst[trip] = xf[trip]; pnow[trip] = True
                    hs.push(trip, tau, xf[trip]); delta[trip] = 0; isI[trip] = False; S = np.flatnonzero(inS); e = eng.sub(S)
                    vf = np.concatenate([yv, c.vk(tau)])
                    if hub == 'shadow': vf[eng.hubs] += delta[eng.hubs]
                    vf[S] = xf[S]; T, idr, Q4, _, _ = eng.dev(vf, e[0], False); Fa, Qa = eng.rowsFQ(vf, T, idr, Q4)
                    Qf[trip] = Qa[trip]; iqf[trip] = -Fa[trip]; last = (e[0], idr, Q4)
                    if tau < sv[14] + 0.5 * hstep: continue
                    h *= 0.5
                if lk >= 0:
                    sc = eng.scope[lk]; hs.nh[sc[inS[sc]]] = 1; h = min(h, 2e-12)
                hf = h; h *= grow(rf)
            # ---------------------------------------------------------------- slab end
            xn = x1m.copy(); xn[S] = xf[S]; idr_c = pd1[0].copy(); Q4_c = pd1[1].copy(); idr_c[last[0]] = last[1]; Q4_c[:, last[0]] = last[2]
            lat = np.flatnonzero(~inS)
            if corr == 'apply':
                xn[lat] += delta[lat]; delta[:] = 0; Fc, Qc, _, _, pdn = eng.full(xn, vk1, False); idr_c, Q4_c = pdn[0], pdn[1]
            else:
                Fc, Qc = eng.rowsFQ(np.concatenate([xn, vk1]), c.T, idr_c, Q4_c)
            dcarry = delta.copy(); dcarry[S] = 0
            hs.push(lat, tsl, xn[lat]); er.chk(tsl, xn)
            if macro == 'hold': dem = ~pnow[S] & (proj[S] <= 0.5) & (tv[S] - np.abs(xf[S] - xst[S]) <= 0.5 * tolr(xn[S]))
            else: dem = (np.abs(xf[S] - x1m[S]) <= 0.25 * tolr(xn[S])) & (ratio[S] <= 1)
            if pr is not None and not inS[pr]: pw.append((tsl, xn[pr]))
            keep = np.zeros(N, bool); keep[S[~dem]] = True; st['demo'] += int(dem.sum())
            x = xn; Q = Qc; iq = -Fc; t = tsl; pdc = (idr_c, Q4_c, pd1[2], pd1[3]); gdc = gd1; cdc = cd1; st['steps'] += 1
            fac = grow(rlat)
            if promoted: fac = min(fac, 1.0)
            H = min(Hs * fac, cap * max(hmin, 0.1 * Hs / max(st['sub'] - ns0, 1)))
            if dbg >= 0: print(f'DBG slab {t0s*1e9:.4f}-{tsl*1e9:.4f} ns row{dbg}: inF0={inF[dbg]} inSend={inS[dbg]} keep={keep[dbg]} ratio={ratio[dbg]:.2e} nh={hs.nh[dbg]} x0={x0s[dbg]:.4f} x1m={x1m[dbg]:.4f} xend={xn[dbg]:.4f} ref={ref.at(tsl)[dbg]:.4f} delta={dcarry[dbg]:.2e} nS={len(S)} promo_tot={st["promo"]}')
        if hit: H = min(H, 2e-12)
    return dict(st, **cnt, err=er.e, erow=er.row, et=er.t, fmean=100 * st['fsum'] / tstop / N, pw=np.array(pw))


# ------------------------------------------------------------------------------- circuits
def set_rail(c, rail):
    c.vdd0 = c.vdd; c.rail = None
    if rail is None: return
    R, Cd = rail; r = c.node(); c.res(r, c.vdd, 1.0 / R)
    if Cd > 0: c.cap(r, c.gnd, Cd)
    c.vdd = r; c.rail = r


def chains(K=40, L=8, rail=None):
    """K chains of L inverters; chain 0 gets a pulse (rise 0.1 ns, fall 1.0 ns), the others have static inputs"""
    c = Ckt(); set_rail(c, rail); act = c.known(*pulse(0.1e-9, 20e-12, 0.9e-9, 2))
    for k in range(K):
        i = act if k == 0 else (c.gnd if k % 2 else c.vdd0)
        for _ in range(L): o = c.node(); c.inv(i, o); i = o
    return c.finalize(), 2e-9


def front(L=200, rail=None):
    """one chain of L inverters; an edge travels the whole chain (no persistent fast set)"""
    c = Ckt(); set_rail(c, rail); i = c.known(*pulse(0.05e-9, 20e-12, 1.0, 1))
    for _ in range(L): o = c.node(); c.inv(i, o); i = o
    return c.finalize(), 2.2e-9


def logic(ng=300, nin=32, nact=8, seed=3, rail=None):
    """random logic (bench.rand_logic's generator); only `nact` of the inputs toggle"""
    r = np.random.default_rng(seed); c = Ckt(); set_rail(c, rail); sig = []
    for k in range(nin):
        v0 = VDD * r.integers(0, 2)
        if k < nact:
            ts = np.sort(r.uniform(0.2e-9, 1.4e-9, 2)); t = [0.0]; v = [v0]
            for tt in ts:
                if tt > t[-1] + 60e-12: t += [tt, tt + 30e-12]; v += [v[-1], VDD - v[-1]]
            sig.append(c.known(t, v))
        else: sig.append(c.known([0], [v0]))
    order = r.permutation(nin); sig = [sig[j] for j in order]
    for _ in range(ng):
        o = c.node(); lo = max(0, len(sig) - 60); a, b = r.integers(lo, len(sig), 2); kind = r.integers(0, 3)
        if kind == 0: c.inv(sig[a], o)
        elif kind == 1: c.nand(sig[a], sig[b], o)
        else: c.nor(sig[a], sig[b], o)
        sig.append(o)
    return c.finalize(), 2e-9


def ringbias(nl=24, nm=48, rail=None):
    """5-stage current-starved ring (fast, persistent) beside a slow nonlinear bias network:
    an RC ladder fed by a slow ramp, mirror stages with 100 fF loads on its taps; the ladder's end
    drives the ring's tail device, whose gate capacitance kicks back into the ladder"""
    c = Ckt(); set_rail(c, rail); vc = c.known([0, 0.5e-9, 6e-9, 1.0], [0.55, 0.55, 0.85, 0.85]); p = vc; taps = []
    for _ in range(nl): n = c.node(); c.res(p, n, 1 / 1.5e3); c.cap(n, c.gnd, 40e-15); taps.append(n); p = n
    for j in range(nm):
        a = c.node(); b = c.node(); tp_ = taps[(j * 7) % nl]
        c.mos(1, tp_, a, c.gnd, 2e-6, 2e-7); c.mos(-1, a, a, c.vdd, 2e-6, 2e-7); c.cap(a, c.gnd, 100e-15)
        c.mos(-1, a, b, c.vdd, 2e-6, 2e-7); c.mos(1, b, b, c.gnd, 1e-6, 2e-7); c.cap(b, c.gnd, 100e-15)
    vs = c.node(); c.mos(1, taps[-1], vs, c.gnd, 6e-6, 1e-7); c.cap(vs, c.gnd, 2e-15)
    rn = [c.node() for _ in range(5)]; c.ringnodes = rn
    for k in range(5):
        c.mos(-1, rn[k - 1], rn[k], c.vdd, 2e-6); c.mos(1, rn[k - 1], rn[k], vs, 1e-6); c.cap(rn[k], c.gnd, 3e-15)
    c.finalize(); c.probe = rn[0]; c.emask = np.ones(c.N); c.emask[rn + [vs]] = 0.0
    return c, 8e-9


def samplehold(ns=16, nl=48, rail=None):
    """sample-and-hold: 1 GHz clock (20 ps edges) on an NMOS switch, 50 fF hold node, a cascade of unity
    OTA buffers (bench.ota_cascade's cell, 150 fF loads) and an RC ladder load; 60 MHz input sine"""
    c = Ckt(); set_rail(c, rail); vin = c.known([0], lambda t: 0.55 + 0.2 * np.sin(2 * np.pi * 6e7 * t)); vb = c.known([0], [0.55])
    clk = c.known(*pulse(0.3e-9, 20e-12, 0.5e-9, 15, v0=VDD, v1=0.0)); hn = c.node(); c.hn = hn
    c.mos(1, clk, vin, hn, 2e-6); c.cap(hn, c.gnd, 50e-15); i = hn
    for _ in range(ns):
        tail = c.node(); d1 = c.node(); o = c.node()
        c.mos(1, i, d1, tail, 4e-6, 2e-7); c.mos(1, o, o, tail, 4e-6, 2e-7); c.mos(-1, d1, d1, c.vdd, 4e-6, 2e-7)
        c.mos(-1, d1, o, c.vdd, 4e-6, 2e-7); c.mos(1, vb, tail, c.gnd, 4e-6, 2e-7); c.cap(o, c.gnd, 150e-15); i = o
    for _ in range(nl): n = c.node(); c.res(i, n, 1 / 2e3); c.cap(n, c.gnd, 30e-15); i = n
    return c.finalize(), 8e-9


def dcop(c, mk=None):
    if c.rail is not None and mk is not None:            # start from the ideal-rail point (rail is node 0)
        ci, _ = mk(rail=None); xi_ = bench.robust_op(ci); x = np.concatenate([[VDD], xi_])
        ok, x2, _ = bench.dc_newton(c, x, c.vk(0.0), clamp=('node', 0.1), itmax=200)
        x = x2 if ok else x
    else: x = bench.robust_op(c)
    if hasattr(c, 'ringnodes'): x[c.ringnodes] = [0.0, VDD, 0.0, VDD, 0.3]
    return x


RAILS = dict(ideal=None, vstiff=(0.2, 50e-12), stiff=(1.0, 2e-12), mid=(5.0, 0.2e-12), weak=(40.0, 0.0))
CIRC = dict(chains=chains, front=front, logic=logic, logic2=lambda rail=None: logic(nact=2, rail=rail), ring=ringbias, sh=samplehold)
VARIANTS = {
    'S1-r3':   dict(audit='eval', leaky=False, corr='carry', sticky=False, redo=False),   # round 3's rule, ported
    'S1-r3a':  dict(audit='eval', leaky=False, corr='apply', sticky=False, redo=False),
    'S1-r3+':  dict(audit='eval', leaky=False, corr='carry', sticky=False),               # + redo on ledger overshoot
    'D1':      dict(audit='free', leaky=True, corr='carry', sticky=True),                 # free audit + leaky ledger + sticky set
    'D1-nolk': dict(audit='free', leaky=False, corr='carry', sticky=True),
    'D1-ns':   dict(audit='free', leaky=True, corr='carry', sticky=False),
    'D1-app':  dict(audit='free', leaky=True, corr='apply', sticky=True),
    'D1-nr':   dict(audit='free', leaky=True, corr='carry', sticky=True, redo=False),
    'D1x7':    dict(audit='free', leaky=True, corr='carry', sticky=True, kappa=1.0),      # threshold = LTE tolerance (trtol x)
    'D1+D2':   dict(audit='free', leaky=True, corr='carry', sticky=True, hub='shadow'),
    'D4':      dict(audit='free', leaky=True, corr='apply', sticky=True, hub='shadow', dlin=5e-3),   # followers stay linear up to 5 mV
    'D4b':     dict(audit='free', leaky=True, corr='apply', sticky=True, hub='shadow', dlin=25e-3),
    'D3':      dict(audit='free', leaky=True, corr='carry', sticky=True, macro='hold'),
    'D3+D2':   dict(audit='free', leaky=True, corr='carry', sticky=True, macro='hold', hub='shadow'),
    'D1-v0':   dict(audit='free', leaky=True, corr='carry', sticky=True, vabs=0.0),              # promotion floor = vntol (1 uV)
    'lte':     dict(audit='free', leaky=True, corr='carry', sticky=False, kappa=1e9),     # no promotion (negative control)
}

if __name__ == '__main__':
    name = sys.argv[1]; rail = sys.argv[2]; vs = sys.argv[3:] or ['S1-r3', 'D1']
    rt = 1e-3; c, tstop = CIRC[name](rail=RAILS[rail]); x0 = dcop(c, CIRC[name]); eng0 = Eng(c, rt)
    print(f"# {name} rail={rail}: N={c.N} rows, M={c.M} MOS, {len(c.caps)} caps, {len(c.ress)} res, hubs={list(eng0.hubs)} (deg {list(eng0.deg[eng0.hubs])}), tstop={tstop*1e9:g} ns, reltol={rt}")
    fn = os.path.join(HERE, f"ref_{name}_{rail}.npz")
    if os.path.exists(fn): z = np.load(fn); ref = Ref(z['t'], z['x'])
    else:
        t0 = time.process_time(); rr = single(c, x0, tstop, 3e-5, store=True); ref = rr['ref']; np.savez(fn, t=ref.t, x=ref.x.astype(np.float32))
        print(f"# reference (single-rate, reltol 3e-5): {rr['steps']} steps, {time.process_time()-t0:.1f} s")
    t0 = time.process_time(); s = single(c, x0, tstop, rt, ref); cpu = time.process_time() - t0; se = s['Ef'] + s['Ev']
    print("variant      macro  rej fail  refined  substeps frej  promo  demo  meanF%  maxF  nsets | unknown-solves  save |  dev-evals(Ef+Ev)   save | newton m/f     | max err(mV) row  t(ns)  err/single | cpu")
    print(f"single      {s['steps']:6d} {s['rej']:4d} {s['fail']:4d} {'-':>8} {'-':>9} {'-':>4} {'-':>6} {'-':>5} {100.0:7.2f} {c.N:5d} {'-':>6} | {s['us']:14d} {1.0:5.2f} | {se:9d}+{0:<8d} {1.0:5.2f} | {s['itm']:6d}/{0:<7d} | {s['err']*1e3:9.3f} {s['erow']:5d} {s['et']*1e9:6.3f} {1.0:9.2f} | {cpu:.1f}")
    def cross(pw):
        t_, v_ = pw[:, 0], pw[:, 1]; k = np.flatnonzero((v_[:-1] < 0.6) & (v_[1:] >= 0.6)); return t_[k] + (0.6 - v_[k]) / (v_[k + 1] - v_[k]) * (t_[k + 1] - t_[k])
    if getattr(c, 'probe', None) is not None:
        cr = cross(np.stack([ref.t, ref.x[:, c.probe]], 1)); cs = cross(s['pw']); per = cr[-1] - cr[-2]
        print(f"# ring: reference {len(cr)} rising crossings, last period {per*1e12:.2f} ps; single: {len(cs)} crossings, last-crossing shift {(cs[-1]-cr[-1])/per:+.4f} cycle")
    for v in vs:
        t0 = time.process_time()
        vn, _, vr = v.partition('@'); rtm = float(vr) if vr else rt
        try: m = multirate(c, x0, tstop, rtm, ref, **VARIANTS[vn])
        except RuntimeError as ex: print(f"{v:8s} FAILED: {ex}"); continue
        cpu = time.process_time() - t0; me = m['Ef'] + m['Ev']
        print(f"{v:11s} {m['steps']:6d} {m['rej']:4d} {m['fail']:4d} {m['refined']:8d} {m['sub']:9d} {m['frej']+m['redo']:4d} {m['promo']:6d} {m['demo']:5d} {m['fmean']:7.2f} {m['fmax']:5d} {m['nsub']:6d} | {m['us']:14d} {s['us']/m['us']:5.2f} | {m['Ef']:9d}+{m['Ev']:<8d} {se/me:5.2f} | {m['itm']:6d}/{m['itf']:<7d} | {m['err']*1e3:9.3f} {m['erow']:5d} {m['et']*1e9:6.3f} {m['err']/max(s['err'],1e-30):9.2f} | {cpu:.1f}" + (f" rep={m['rep']}" if m['rep'] else '') + (f" ring: {len(cross(m['pw']))} crossings, shift {(cross(m['pw'])[-1]-cr[-1])/per:+.4f} cyc" if getattr(c, 'probe', None) is not None else ''))
