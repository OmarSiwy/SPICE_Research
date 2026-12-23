#!/usr/bin/env python3
"""Round-3 'prelayout' test bench.  Run consumers with python3 -I.

Device: smooth EKV-style MOSFET (interpolated weak/strong inversion, CLM), charge storing:
nonlinear inversion charge (Meyer-like, 50/50 partition, charge conserving), linear overlaps,
nonlinear junction depletion charges on drain and source.  Hand-written derivatives.
Circuit: nodal KCL, unknown node voltages only; sources are known node voltages vk(t).
Residual  R(x) = F(x) + dQ(x)/dt,  trapezoid in charge form, voltage LTE by third divided difference.
"""
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as spla

DEBUG = False
UT = 0.02585; VT0 = 0.35; NF = 1.3; KPN = 300e-6; KPP = 120e-6; LAM = 0.08; EPS2 = 1e-6
COX = 0.012; COV = 0.3e-9; CJW = 0.8e-9; PHI = 0.8; MJ = 0.4; FC = 0.5; DEL = 1e-9; VDD = 1.2


def softplus(x):
    e = np.exp(-np.abs(x))
    return np.maximum(x, 0) + np.log1p(e), np.where(x >= 0, 1.0, e) / (1 + e)


def qj(v, cj0):
    vc = np.minimum(v, FC * PHI); a = 1 - vc / PHI; p = a ** (-MJ)
    return cj0 * PHI / (1 - MJ) * (1 - a * p) + cj0 * p * (v - vc), cj0 * p


def mos_eval(vg, vd, vs, kp, W, L, deriv=True):
    """n-type, bulk-referenced.  -> ids, (gm,gd,gs), (Qg,Qd,Qs), C[3][3]"""
    Is = 2 * NF * kp * W / L * UT * UT
    vp = (vg - VT0) / NF
    Lf, sf = softplus((vp - vs) / (2 * UT)); Lr, sr = softplus((vp - vd) / (2 * UT))
    i0 = Lf * Lf - Lr * Lr
    vds = vd - vs; sq = np.sqrt(vds * vds + EPS2); clm = 1 + LAM * sq
    ids = Is * i0 * clm
    cg = COX * W * L; qsc = cg * 2 * NF * UT * (2 / 3)
    den = Lf + Lr + DEL; num = Lf * Lf + Lf * Lr + Lr * Lr
    qi = qsc * num / den
    cov = COV * W; cgb = 0.1 * cg
    qjs, cjs = qj(-vs, CJW * W); qjd, cjd = qj(-vd, CJW * W)
    Qg = qi + cov * (2 * vg - vs - vd) + cgb * vg
    Qd = -0.5 * qi - cov * (vg - vd) - qjd
    Qs = -0.5 * qi - cov * (vg - vs) - qjs
    if not deriv:
        return ids, None, (Qg, Qd, Qs), None
    a = 1 / (2 * UT)
    dLf_g = sf * a / NF; dLf_s = -sf * a; dLr_g = sr * a / NF; dLr_d = -sr * a
    di_g = 2 * (Lf * dLf_g - Lr * dLr_g); di_d = -2 * Lr * dLr_d; di_s = 2 * Lf * dLf_s
    dc = LAM * vds / sq
    gm = Is * clm * di_g; gd = Is * (clm * di_d + i0 * dc); gs = Is * (clm * di_s - i0 * dc)
    dqa = qsc * ((2 * Lf + Lr) * den - num) / (den * den); dqb = qsc * ((2 * Lr + Lf) * den - num) / (den * den)
    qg_ = dqa * dLf_g + dqb * dLr_g; qd_ = dqb * dLr_d; qs_ = dqa * dLf_s
    C = [[qg_ + 2 * cov + cgb, qd_ - cov, qs_ - cov],
         [-0.5 * qg_ - cov, -0.5 * qd_ + cov + cjd, -0.5 * qs_],
         [-0.5 * qg_ - cov, -0.5 * qd_, -0.5 * qs_ + cov + cjs]]
    return ids, (gm, gd, gs), (Qg, Qd, Qs), C


class PWL:
    def __init__(s): s.t = []; s.v = []
    def add(s, t, v): s.t.append(np.asarray(t, float)); s.v.append(v if callable(v) else np.asarray(v, float)); return len(s.t) - 1


class Ckt:
    def __init__(s):
        s.nu = 0; s.pw = PWL(); s.dev = []; s.caps = []; s.ress = []; s.cells = {}
        s.gnd = s.known([0], [0.0]); s.vdd = s.known([0], [VDD])
    def node(s): s.nu += 1; return s.nu - 1
    def known(s, t, v): return -(s.pw.add(t, v) + 1)
    def mos(s, typ, g, d, sn, W, L=1e-7, b=None):
        if b is None: b = s.gnd if typ > 0 else s.vdd
        s.dev.append((typ, g, d, sn, b, W, L)); return len(s.dev) - 1
    def cap(s, a, b, c): s.caps.append((a, b, c))
    def res(s, a, b, g): s.ress.append((a, b, g))
    def cell(s, kind, devs): s.cells.setdefault(kind, []).append(devs)
    # gates
    def inv(s, i, o, wn=1e-6, wp=2e-6, cl=1e-15):
        a = s.mos(-1, i, o, s.vdd, wp); b = s.mos(1, i, o, s.gnd, wn); s.cap(o, s.gnd, cl); s.cell('inv', [a, b])
    def nand(s, i1, i2, o, cl=1e-15):
        m = s.node()
        d = [s.mos(-1, i1, o, s.vdd, 2e-6), s.mos(-1, i2, o, s.vdd, 2e-6), s.mos(1, i1, o, m, 2e-6), s.mos(1, i2, m, s.gnd, 2e-6)]
        s.cap(o, s.gnd, cl); s.cell('nand', d)
    def nor(s, i1, i2, o, cl=1e-15):
        m = s.node()
        d = [s.mos(1, i1, o, s.gnd, 1e-6), s.mos(1, i2, o, s.gnd, 1e-6), s.mos(-1, i1, m, s.vdd, 4e-6), s.mos(-1, i2, o, m, 4e-6)]
        s.cap(o, s.gnd, cl); s.cell('nor', d)

    def finalize(s):
        N = s.N = s.nu; K = s.K = len(s.pw.t); NK = s.NK = N + K
        fx = lambda a: np.where(np.asarray(a) >= 0, np.asarray(a), N + (-np.asarray(a) - 1))
        D = np.array(s.dev, float); s.M = M = len(s.dev)
        s.typ = D[:, 0]; s.T = T = fx(D[:, 1:5].astype(int).T)      # (4,M) g,d,s,b
        s.W = D[:, 5]; s.L = D[:, 6]; s.kp = np.where(s.typ > 0, KPN, KPP)
        _, s.grp = np.unique(np.stack([s.typ, s.W, s.L], 1), axis=0, return_inverse=True); s.grp = s.grp.ravel()
        rG = np.broadcast_to(T[1:3][:, None, :], (2, 4, M)).ravel(); cG = np.broadcast_to(T[None, :, :], (2, 4, M)).ravel()
        rC = np.broadcast_to(T[:, None, :], (4, 4, M)).ravel(); cC = np.broadcast_to(T[None, :, :], (4, 4, M)).ravel()
        def lin(lst):
            if not lst: return np.zeros(0, int), np.zeros(0, int), np.zeros(0)
            a = fx([e[0] for e in lst]); b = fx([e[1] for e in lst]); g = np.array([e[2] for e in lst])
            return np.concatenate([a, a, b, b]), np.concatenate([a, b, a, b]), np.concatenate([g, -g, -g, g])
        rR, cR, vR = lin(s.ress); rL, cL, vL = lin(s.caps)
        s.Gl = sp.csr_matrix((vR, (rR, cR)), shape=(NK, NK))[:N]; s.Cl = sp.csr_matrix((vL, (rL, cL)), shape=(NK, NK))[:N]
        dg = np.arange(N)
        rows = np.concatenate([rG, rC, rR, rL, dg]); cols = np.concatenate([cG, cC, cR, cL, dg])
        keep = (rows < N) & (cols < N)
        Pm = sp.csc_matrix((np.ones(keep.sum()), (rows[keep], cols[keep])), shape=(N, N)); Pm.sum_duplicates(); Pm.sort_indices()
        s.ind = Pm.indices; s.ptr = Pm.indptr; s.nnz = Pm.nnz
        keys = np.repeat(np.arange(N), np.diff(Pm.indptr)).astype(np.int64) * N + Pm.indices
        pos = np.searchsorted(keys, cols[keep].astype(np.int64) * N + rows[keep])
        sec = np.cumsum([0, len(rG), len(rC), len(rR), len(rL), N]); kc = np.concatenate([[0], np.cumsum(keep)])
        def part(i): return keep[sec[i]:sec[i + 1]], pos[kc[sec[i]]:kc[sec[i + 1]]]
        s.kG, s.pG = part(0); s.kC, s.pC = part(1)
        kR, pR = part(2); kL, pL = part(3); _, s.pD = part(4)
        s.GlD = np.bincount(pR, vR[kR], s.nnz); s.ClD = np.bincount(pL, vL[kL], s.nnz)
        s.Td = T[1]; s.Ts = T[2]; s.Tr = T.ravel()
        s.bps = np.unique(np.concatenate(s.pw.t)); s.cnt = dict(Ef=0, Ev=0); s.hook = None; s.acc = None; s.mem = None
        s.cellidx = {k: np.array(v) for k, v in s.cells.items()}
        return s

    def vk(s, t): return np.array([b(t) if callable(b) else np.interp(t, a, b) for a, b in zip(s.pw.t, s.pw.v)])

    def devv(s, x, vk):
        vf = np.concatenate([x, vk]); v4 = vf[s.T]; vb = v4[3]
        return vf, s.typ * (v4[0] - vb), s.typ * (v4[1] - vb), s.typ * (v4[2] - vb)

    def raw(s, vg, vd, vs, deriv, idx=None):
        """device outputs as arrays: ids, g(3,M), Q(3,M), C(3,3,M) (n-coordinates)"""
        if idx is None: kp, W, L = s.kp, s.W, s.L
        else: kp, W, L = s.kp[idx], s.W[idx], s.L[idx]; vg, vd, vs = vg[idx], vd[idx], vs[idx]
        ids, g, Q, C = mos_eval(vg, vd, vs, kp, W, L, deriv)
        s.cnt['Ef' if deriv else 'Ev'] += len(ids)
        return ids, (np.array(g) if deriv else None), np.array(Q), (np.array(C) if deriv else None)

    def outputs(s, vg, vd, vs, deriv):
        """applies the optional accelerators (temporal bypass, state de-duplication)"""
        a = s.acc
        if a is None: return s.raw(vg, vd, vs, deriv)
        m = s.mem; V = np.stack([vg, vd, vs])
        if m is None:
            ids, g, Q, C = s.raw(vg, vd, vs, True); s.mem = dict(V=V.copy(), ids=ids, g=g, Q=Q, C=C); return ids, g, Q, C
        need = np.ones(s.M, bool)
        if a.get('byp') is not None and (a.get('first') or s.iterk >= 2):
            rel, ab = a['byp']; dv = np.abs(V - m['V'])
            need = (dv > rel * np.maximum(np.abs(V), np.abs(m['V'])) + ab).any(0)
        idx = np.flatnonzero(need)
        if len(idx):
            if a.get('dq') is not None:
                q = a['dq']; Vi = V[:, idx]
                key = (np.round(Vi / q).astype(np.int64) if q > 0 else Vi.view(np.int64)).astype(np.uint64)
                h = key[0] * np.uint64(0x9E3779B97F4A7C15) ^ key[1] * np.uint64(0xC2B2AE3D27D4EB4F) ^ key[2] * np.uint64(0x165667B19E3779F9) ^ (s.grp[idx].astype(np.uint64) * np.uint64(0x27D4EB2F165667C5))
                _, first, inv = np.unique(h, return_index=True, return_inverse=True)
                rep = idx[first]
                ids, g, Q, C = s.raw(vg, vd, vs, True, rep)
                m['V'][:, rep] = V[:, rep]; m['ids'][rep] = ids; m['g'][:, rep] = g; m['Q'][:, rep] = Q; m['C'][:, :, rep] = C
                src = rep[inv]          # every needed instance copies its representative's record
                m['V'][:, idx] = m['V'][:, src]; m['ids'][idx] = m['ids'][src]; m['g'][:, idx] = m['g'][:, src]
                m['Q'][:, idx] = m['Q'][:, src]; m['C'][:, :, idx] = m['C'][:, :, src]
            else:
                ids, g, Q, C = s.raw(vg, vd, vs, True, idx)
                m['V'][:, idx] = V[:, idx]; m['ids'][idx] = ids; m['g'][:, idx] = g; m['Q'][:, idx] = Q; m['C'][:, :, idx] = C
        dv = V - m['V']                                   # first-order replay for everything not evaluated at V
        ids = m['ids'] + (m['g'] * dv).sum(0); Q = m['Q'] + np.einsum('abm,bm->am', m['C'], dv)
        return ids, m['g'], Q, m['C']

    def ev(s, x, vk, deriv=True, gmin=1e-12, vlim=None):
        """-> F (N), Qn (N), Gdata, Cdata (csc data arrays).  vlim: device linearisation voltages (limiting)."""
        vf, vg, vd, vs = s.devv(x, vk)
        if s.hook is not None: s.hook(vg, vd, vs, deriv)
        if vlim is None: ids, g, Q, C = s.outputs(vg, vd, vs, deriv)
        else:
            ids, g, Q, C = s.raw(vlim[0], vlim[1], vlim[2], True)
            s.last = (ids, g)
            dv = np.stack([vg - vlim[0], vd - vlim[1], vs - vlim[2]]); ids = ids + (g * dv).sum(0)
        N, NK = s.N, s.NK; idr = s.typ * ids
        F = (np.bincount(s.Td, idr, NK) - np.bincount(s.Ts, idr, NK))[:N] + s.Gl @ vf + gmin * x
        Q4 = np.empty((4, s.M)); Q4[:3] = s.typ * Q; Q4[3] = -Q4[:3].sum(0)
        Qn = np.bincount(s.Tr, Q4.ravel(), NK)[:N] + s.Cl @ vf
        if not deriv: return F, Qn, None, None
        g4 = np.empty((2, 4, s.M)); g4[0, :3] = g; g4[0, 3] = -g.sum(0); g4[1] = -g4[0]
        Gd = np.bincount(s.pG, g4.ravel()[s.kG], s.nnz) + s.GlD; Gd[s.pD] += gmin
        C4 = np.empty((4, 4, s.M)); C4[:3, :3] = C; C4[:3, 3] = -C4[:3, :3].sum(1); C4[3] = -C4[:3].sum(0)
        Cd = np.bincount(s.pC, C4.ravel()[s.kC], s.nnz) + s.ClD
        return F, Qn, Gd, Cd

    def mat(s, data): return sp.csc_matrix((data, s.ind, s.ptr), shape=(s.N, s.N))
    def lu(s, data): return spla.splu(s.mat(data), permc_spec='COLAMD')


# ------------------------------------------------------------------ circuits
def pulse(t0, tr, period, n, v0=0.0, v1=VDD):
    t = [0.0]; v = [v0]; lv = v0
    for i in range(n):
        tt = t0 + i * period; nv = v1 if lv == v0 else v0
        t += [tt, tt + tr]; v += [lv, nv]; lv = nv
    return t, v


def inv_chain(n, tr=20e-12):
    c = Ckt(); i = c.known(*pulse(50e-12, tr, 1.0, 1)); c.inp = i
    for _ in range(n): o = c.node(); c.inv(i, o); i = o
    return c.finalize()


def ring(n):
    c = Ckt(); nodes = [c.node() for _ in range(n)]
    for k in range(n): c.inv(nodes[k - 1], nodes[k])
    return c.finalize()


def rand_logic(ng, nin=32, seed=1, span=60, tstop=2e-9):
    r = np.random.default_rng(seed); c = Ckt(); sig = []
    for _ in range(nin):
        k = r.integers(1, 4); ts = np.sort(r.uniform(0.1e-9, tstop * 0.8, k)); t = [0.0]; v = [VDD * r.integers(0, 2)]
        for tt in ts:
            if tt > t[-1] + 30e-12: t += [tt, tt + 30e-12]; v += [v[-1], VDD - v[-1]]   # keep the PWL monotone in time
        sig.append(c.known(t, v))
    for _ in range(ng):
        o = c.node(); lo = max(0, len(sig) - span); a, b = r.integers(lo, len(sig), 2); kind = r.integers(0, 3)
        if kind == 0: c.inv(sig[a], o)
        elif kind == 1: c.nand(sig[a], sig[b], o)
        else: c.nor(sig[a], sig[b], o)
        sig.append(o)
    return c.finalize()


def ota_cascade(k, f=2e8, amp=0.15, vcm=0.7, tstop=20e-9):
    c = Ckt(); i = c.known([0], lambda t: vcm + amp * np.sin(2 * np.pi * f * t)); vb = c.known([0], [0.55])
    for _ in range(k):
        tail = c.node(); d1 = c.node(); o = c.node()
        dv = [c.mos(1, i, d1, tail, 4e-6, 2e-7), c.mos(1, o, o, tail, 4e-6, 2e-7), c.mos(-1, d1, d1, c.vdd, 4e-6, 2e-7),
              c.mos(-1, d1, o, c.vdd, 4e-6, 2e-7), c.mos(1, vb, tail, c.gnd, 4e-6, 2e-7)]
        c.cap(o, c.gnd, 20e-15); c.cell('ota', dv); i = o
    return c.finalize()


def sram(ncell, nwl=2, per_wl=16):
    c = Ckt(); bl = c.known([0], [VDD]); blb = c.known([0], [0.0]); off = c.known([0], [0.0])
    wls = [c.known(*pulse(0.2e-9 + 0.4e-9 * j, 20e-12, 0.15e-9, 2)) for j in range(nwl)]; c.q = []
    for k in range(ncell):
        q = c.node(); qb = c.node(); wl = wls[k // per_wl] if k < nwl * per_wl else off
        dv = [c.mos(-1, qb, q, c.vdd, 1e-6), c.mos(1, qb, q, c.gnd, 2e-6), c.mos(-1, q, qb, c.vdd, 1e-6), c.mos(1, q, qb, c.gnd, 2e-6),
              c.mos(1, wl, q, bl, 3e-6), c.mos(1, wl, qb, blb, 3e-6)]
        c.cap(q, c.gnd, 0.5e-15); c.cap(qb, c.gnd, 0.5e-15); c.cell('sram', dv); c.q.append((q, qb))
    return c.finalize()


def betamult(K=4.0, R=5e3, rleak=1e8):
    """self-biased beta-multiplier loop (bandgap-like: a start-up-less loop with more than one DC solution)"""
    c = Ckt(); n1 = c.node(); n2 = c.node(); ns = c.node()
    c.mos(1, n1, n1, c.gnd, 2e-6, 4e-7); c.mos(1, n1, n2, ns, 2e-6 * K, 4e-7); c.res(ns, c.gnd, 1 / R)
    c.mos(-1, n2, n2, c.vdd, 4e-6, 4e-7); c.mos(-1, n2, n1, c.vdd, 4e-6, 4e-7)
    c.res(n1, c.gnd, 1 / rleak); c.res(n2, c.vdd, 1 / rleak)
    return c.finalize()


def stack(n):
    c = Ckt(); top = c.node(); c.mos(-1, c.gnd, top, c.vdd, 0.5e-6); d = top
    for k in range(n):
        sn = c.node() if k < n - 1 else c.gnd; c.mos(1, c.vdd, d, sn, 2e-6); d = sn
    return c.finalize()


# ------------------------------------------------------------------ transient
def tran(c, x0, tstop, mode='ng', pred=0, lte=1.0, reltol=1e-3, vntol=1e-6, trtol=7.0, h0=1e-13, hmax=None, itmax=40, probe=None, mem=3):
    N = c.N; cnt = dict(Ef=0, Ev=0, LU=0, S=0, steps=0, rej=0, fail=0, it=0, one=0)
    e0 = dict(c.cnt); probe = np.arange(min(N, 16)) if probe is None else np.asarray(probe)
    t = 0.0; x = x0.copy(); c.iterk = 2; c.mem = None
    F, Q, _, _ = c.ev(x, c.vk(0.0), False); iq = -F
    ht = [0.0]; hx = [x.copy()]; ts = [0.0]; xs = [x[probe].copy()]; h = h0; hmax = hmax or tstop / 50
    bps = []
    for b_ in list(c.bps[(c.bps > 0) & (c.bps < tstop)]) + [tstop]:
        if not bps or b_ > bps[-1] + 2e-14: bps.append(b_)
    bps[-1] = tstop; bi = 0; st = dict(G=None)
    tol = lambda d, a, b: np.all(np.abs(d) <= reltol * np.maximum(np.abs(a), np.abs(b)) + vntol)

    def full(xx, vk):
        cnt['it'] += 1; return c.ev(xx, vk, True)

    def val(xx, vk): return c.ev(xx, vk, False)[:2]

    def newton(xg, vk, a, Qn, iqn):
        xx = xg.copy()
        if mode in ('ng', 'acc1', 'cconf', 'oneiter'):
            for k in range(1, itmax + 1):
                c.iterk = k; F, Q, Gd, Cd = full(xx, vk); R = F + a * (Q - Qn) - iqn
                lu = c.lu(Gd + a * Cd); cnt['LU'] += 1; d = -lu.solve(R); cnt['S'] += 1; xn = xx + d
                if not np.all(np.isfinite(xn)): return None
                cv = tol(d, xx, xn)
                if mode == 'oneiter': return xn, Q + c.mat(Cd) @ d
                if mode == 'ng' and cv and k >= 2: return xx, Q
                if mode == 'acc1' and cv:
                    cnt['one'] += (k == 1); return xx, Q
                if mode == 'cconf':
                    Fv, Qv = val(xn, vk); dc = -lu.solve(Fv + a * (Qv - Qn) - iqn); cnt['S'] += 1
                    if tol(dc, xn, xn + dc):
                        cnt['one'] += (k == 1); return xn, Qv
                    xn = xn + dc
                xx = xn
            return None
        # chord family: held G,C planes, values-only evaluations
        for attempt in range(3):
            c.iterk = 1
            if st['G'] is None or attempt > 0:
                F, Q, st['G'], st['C'] = full(xx, vk); st['a'] = None
            else: F, Q = val(xx, vk)
            if st['a'] != a: st['lu'] = c.lu(st['G'] + a * st['C']); st['a'] = a; cnt['LU'] += 1
            lu = st['lu']; S = []; dF = []; dG = []; fp = gp = None; dn0 = None
            for k in range(1, 9):
                f = -lu.solve(F + a * (Q - Qn) - iqn); cnt['S'] += 1
                if mode == 'broyden' and S:
                    for j in range(len(S) - 1): f = f + S[j + 1] * (S[j] @ f) / (S[j] @ S[j])
                    den = 1 - (S[-1] @ f) / (S[-1] @ S[-1])
                    if abs(den) < 1e-3: break
                    f = f / den
                if tol(f, xx, xx + f): return xx, Q
                dn = np.abs(f).max()
                if not np.isfinite(dn) or (dn0 is not None and k >= 3 and dn > 0.7 * dn0): break
                dn0 = dn; step = f
                if mode == 'anderson':
                    g = xx + f
                    if fp is not None:
                        dF.append(f - fp); dG.append(g - gp); dF = dF[-mem:]; dG = dG[-mem:]
                        gam = np.linalg.lstsq(np.array(dF).T, f, rcond=None)[0]; step = g - np.array(dG).T @ gam - xx
                    fp = f; gp = g
                S.append(step); xx = xx + step; F, Q = val(xx, vk)
        return None

    half = False
    while t < tstop * (1 - 1e-12):
        h = min(h, hmax); tn = t + h; hit = False; half_next = False
        gap = bps[bi] - t
        if h >= gap * (1 - 1e-3) or (half and h >= 0.4 * gap): tn = bps[bi]; h = gap; hit = True
        elif h > 0.5 * gap: h = 0.5 * gap; tn = t + h; half_next = True   # no sliver step in front of a breakpoint
        vk = c.vk(tn); a = 2 / h; n = len(ht); o = min(pred, n - 1)
        if o and h > 4 * (ht[-1] - ht[-2]): o = 0                # extrapolation guard
        if o == 0: xg = x
        elif o == 1: xg = hx[-1] + (hx[-1] - hx[-2]) * (h / (ht[-1] - ht[-2]))
        else:
            t0, t1, t2 = ht[-3:]; l0 = (tn - t1) * (tn - t2) / ((t0 - t1) * (t0 - t2)); l1 = (tn - t0) * (tn - t2) / ((t1 - t0) * (t1 - t2)); l2 = (tn - t0) * (tn - t1) / ((t2 - t0) * (t2 - t1))
            xg = l0 * hx[-3] + l1 * hx[-2] + l2 * hx[-1]
        try: r = newton(xg, vk, a, Q, iq)
        except RuntimeError: r = None
        if r is None:
            cnt['fail'] += 1; h /= 8; st['G'] = None; c.mem = None; half = False
            if h < 1e-18: raise RuntimeError('timestep too small')
            continue
        xp, Qp = r; ratio = 0.0
        if DEBUG and not (np.all(np.isfinite(xp)) and np.all(np.isfinite(Qp)) and h > 0): print('DBG nonfinite publish', mode, t, h, tn, bps[bi], np.isfinite(xp).all(), np.isfinite(Qp).all())
        if n >= 3:
            T4 = ht[-3:] + [tn]; X4 = hx[-3:] + [xp]
            d1 = [(X4[i + 1] - X4[i]) / (T4[i + 1] - T4[i]) for i in range(3)]; d2 = [(d1[i + 1] - d1[i]) / (T4[i + 2] - T4[i]) for i in range(2)]
            err = h ** 3 * np.abs((d2[1] - d2[0]) / (T4[3] - T4[0])) / 2
            ratio = np.max(err / (lte * trtol * (reltol * np.maximum(np.abs(xp), np.abs(x)) + vntol)))
        if ratio > 1.0:
            cnt['rej'] += 1; h *= max(0.25, 0.9 * ratio ** (-1 / 3)); half = False; continue
        iq = a * (Qp - Q) - iq; Q = Qp; x = xp; t = tn; cnt['steps'] += 1; half = half_next
        ht.append(t); hx.append(x.copy()); ht = ht[-3:]; hx = hx[-3:]; ts.append(t); xs.append(x[probe].copy())
        h *= min(2.0, 0.9 * max(ratio, 1e-9) ** (-1 / 3)) if n >= 3 else 2.0
        if hit:
            bi += 1; ht = ht[-1:]; hx = hx[-1:]; h = min(h, 2e-12)
    cnt['Ef'] = (c.cnt['Ef'] - e0['Ef']) / c.M; cnt['Ev'] = (c.cnt['Ev'] - e0['Ev']) / c.M
    return dict(t=np.array(ts), x=np.array(xs), cnt=cnt, xend=x)


def dc_newton(c, x0, vk, gmin=1e-12, itmax=100, clamp=None, reltol=1e-3, vntol=1e-6, abstol=1e-12, scale=1.0):
    """plain Newton for F(x)=0.  clamp: None | ('scale',dv) whole update scaled | ('node',dv) per-node clip"""
    x = x0.copy()
    for k in range(1, itmax + 1):
        F, _, Gd, _ = c.ev(x, vk * scale, True, gmin)
        try: d = -c.lu(Gd).solve(F)
        except RuntimeError: return False, x, k
        if not np.all(np.isfinite(d)): return False, x, k
        lim = False
        if clamp is not None:
            m = np.abs(d).max()
            if m > clamp[1]:
                lim = True; d = d * (clamp[1] / m) if clamp[0] == 'scale' else np.clip(d, -clamp[1], clamp[1])
        xn = x + d
        if not lim and np.all(np.abs(d) <= reltol * np.maximum(np.abs(x), np.abs(xn)) + vntol): return True, xn, k
        x = xn
    return False, x, itmax


def dc_resid(c, x, vk, gmin=1e-12): return np.abs(c.ev(x, vk, False, gmin)[0]).max()


# ------------------------------------------------------------------ DC helpers
from scipy.sparse.csgraph import connected_components


def scc_levels(c):
    """SCCs of the signal-flow graph (gate->drain, gate->source, drain<->source, resistors both ways) and their DAG level"""
    N = c.N; g, d, s_ = c.T[0], c.T[1], c.T[2]
    fx = lambda a: np.where(np.asarray(a) >= 0, np.asarray(a), N + (-np.asarray(a) - 1))
    ra = fx([e[0] for e in c.ress]).astype(int) if c.ress else np.zeros(0, int); rb = fx([e[1] for e in c.ress]).astype(int) if c.ress else np.zeros(0, int)
    src = np.concatenate([g, g, d, s_, ra, rb]); dst = np.concatenate([d, s_, s_, d, rb, ra]); m = (src < N) & (dst < N); src = src[m]; dst = dst[m]
    A = sp.csr_matrix((np.ones(len(src)), (src, dst)), shape=(N, N))
    nc, lab = connected_components(A, directed=True, connection='strong')
    es = lab[src]; ed = lab[dst]; k = es != ed; pr = np.unique(es[k].astype(np.int64) * nc + ed[k]); es = pr // nc; ed = pr % nc
    Cg = sp.csr_matrix((np.ones(len(es)), (es, ed)), shape=(nc, nc)); indeg = np.bincount(ed, minlength=nc)
    lev = np.zeros(nc, int); fr = np.flatnonzero(indeg == 0); L = 0
    while fr.size:
        lev[fr] = L; suc = Cg[fr].indices; indeg -= np.bincount(suc, minlength=nc); u = np.unique(suc); fr = u[indeg[u] == 0]; L += 1
    return lab, lev


def wave_init(c, x0, vk, gmin=1e-12, iters=30, clampv=0.3, reltol=1e-3, vntol=1e-6):
    """level-by-level block nonlinear Gauss-Seidel over the SCC DAG.  -> x, device evaluations / M, levels, largest SCC"""
    N, NK = c.N, c.NK; lab, lev = scc_levels(c); nl = lev[lab]
    dl = np.where(c.Td < N, nl[np.minimum(c.Td, N - 1)], -1); sl = np.where(c.Ts < N, nl[np.minimum(c.Ts, N - 1)], -1)
    order = np.argsort(nl, kind='stable'); cut = np.searchsorted(nl[order], np.arange(lev.max() + 2))
    dord = np.argsort(dl, kind='stable'); dcut = np.searchsorted(dl[dord], np.arange(lev.max() + 2))
    sord = np.argsort(sl, kind='stable'); scut = np.searchsorted(sl[sord], np.arange(lev.max() + 2))
    x = x0.copy(); ne = 0; loc = np.full(NK, -1); T = c.T; haveR = bool(c.ress)
    for L in range(lev.max() + 1):
        S = order[cut[L]:cut[L + 1]]; n = len(S); loc[S] = np.arange(n)
        dv = np.union1d(dord[dcut[L]:dcut[L + 1]], sord[scut[L]:scut[L + 1]]); Tl = T[:, dv]; lr = loc[Tl]; typ = c.typ[dv]
        GS = c.Gl[S][:, S].toarray() if haveR else 0.0
        for it in range(iters):
            vf = np.concatenate([x, vk]); v4 = vf[Tl]; vb = v4[3]
            ids, g, _, _ = mos_eval(typ * (v4[0] - vb), typ * (v4[1] - vb), typ * (v4[2] - vb), c.kp[dv], c.W[dv], c.L[dv], True); ne += len(dv)
            idr = typ * ids; md = lr[1] >= 0; ms = lr[2] >= 0
            F = np.bincount(lr[1][md], idr[md], n) - np.bincount(lr[2][ms], idr[ms], n) + gmin * x[S]
            if haveR: F = F + (c.Gl @ vf)[S]
            g4 = np.stack([g[0], g[1], g[2], -(g[0] + g[1] + g[2])])
            J = np.zeros((n, n)) + GS if n <= 400 else None; rr = []; cc = []; vv = []
            for row, sg in ((1, 1.0), (2, -1.0)):
                for col in range(4):
                    m = (lr[row] >= 0) & (lr[col] >= 0)
                    if J is not None: np.add.at(J, (lr[row][m], lr[col][m]), sg * g4[col][m])
                    else: rr.append(lr[row][m]); cc.append(lr[col][m]); vv.append(sg * g4[col][m])
            if J is not None:
                J[np.arange(n), np.arange(n)] += gmin; d = np.linalg.solve(J, -F)
            else:
                Js = sp.csc_matrix((np.concatenate(vv), (np.concatenate(rr), np.concatenate(cc))), shape=(n, n)) + gmin * sp.identity(n, format='csc')
                d = spla.spsolve(Js, -F)
            lim = np.abs(d).max() > clampv; d = np.clip(d, -clampv, clampv); xo = x[S]; x[S] = xo + d
            if not lim and np.all(np.abs(d) <= reltol * np.maximum(np.abs(xo), np.abs(x[S])) + vntol): break
        loc[S] = -1
    return x, ne / c.M, int(lev.max() + 1), int(np.bincount(lab).max())


def robust_op(c, x0=None, t=0.0):
    vk = c.vk(t); x0 = np.zeros(c.N) if x0 is None else x0
    x, _, _, _ = wave_init(c, x0, vk)
    ok, x, k = dc_newton(c, x, vk, clamp=('node', 0.3), itmax=300)
    if not ok: raise RuntimeError('robust_op failed')
    return x
