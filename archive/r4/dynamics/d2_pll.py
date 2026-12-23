#!/usr/bin/env python3
"""d2_pll.py -- round 4, lane `dynamics`: a charge-pump PLL locked from a reference-frequency step.

Model (one trajectory for every method):
  VCO      LC Van der Pol, varactor C(vc) = C0/(1+KV (vc-VC0))^2   (1 GHz at vc = 0.6 V, 400 MHz/V), charge form
  divider  counts rising zero crossings of the VCO voltage, one output edge per NDIV crossings (discrete state)
  PFD      tri-state, reset TRST after both outputs are high (discrete state, events)
  pump     ICP (up(t) - dn(t)), up and dn are 50 ps ramps started by the PFD (digital-to-analog ramps, corners)
  filter   C2 on vc, R1 + C1 in series (third-order type-II loop)
Reference: DOP853 at rtol 1e-10 between events, events at their exact times.
Methods
  T    trapezoid, LTE by divided differences, corners landed with a restart (backward Euler, step / 10),
       the divider's waking crossing landed by reject-and-retry inside ttol              (incumbent)
  B    B5: TR-BDF2, embedded error estimate, corners clipped without restart, the divider's edge located
       as a root of the step's quadratic dense output and the step truncated there
  EU   unwarped envelope: VCO states on a collocation (HB) fast axis at the fixed final carrier N f_ref,
       slow axis by B; divider edge located on the phase read from the envelope
  EW   S4 (warped envelope: local frequency is an unknown, one phase condition) + D5 phase events:
       the divider's edge is a root of  phi(t) - tau_z(t) = N k  on the slow dense output
  PM   D6: quasi-static phase macromodel: f(vc), tau_z(vc) tabulated from 9 autonomous HB solves; 3 unknowns
Counts: accepted steps, LTE rejections, event rejections, Newton iterations, VCO device evaluations
(one per time-domain iterate, S per envelope iterate), digital events delivered to the PFD/divider.
usage: d2_pll.py [tstop_us] [methods] [rt list]
"""
import sys, time, math
import numpy as np
from scipy.integrate import solve_ivp

Lh = 1e-9; C0 = 1 / ((2 * math.pi * 1e9) ** 2 * Lh); G1 = 0.03; G3 = 0.16; KV = 0.4; VC0 = 0.6; NDIV = 16
ICP = 1e-4; R1 = 4e3; C1 = 100e-12; C2 = 6.25e-12; TR = 50e-12; TRST = 0.2e-9; STEP = 1.12
import os
CFG = os.environ.get('PLL', 'noslip'); NDIV = int(os.environ.get('NDIV', NDIV))
if CFG == 'fast': R1 = 2e3; C1 = 400e-12; C2 = 1e-12          # vc steps by ICP R1 = 0.2 V within R1 C2 = 2 ns = 2 VCO cycles
if CFG == 'slip': R1 = 2e3; C1 = 400e-12; C2 = 25e-12        # ICP R1 KV = 8% < the 12% step: the loop must slip cycles
GAM = 2 - math.sqrt(2); KG = (-3 * GAM ** 2 + 4 * GAM - 2) / (12 * (2 - GAM)); TRTOL = 7.0
BC1 = (2 - GAM) / (1 - GAM); BCG = 1 / (GAM * (1 - GAM)); BC0 = (1 - GAM) / GAM


def Cv(vc): return C0 / (1 + KV * (vc - VC0)) ** 2
def dCv(vc): return -2 * KV * C0 / (1 + KV * (vc - VC0)) ** 3


class Dig:
    """PFD + divider: discrete state, pump ramps, corner schedule"""
    def __init__(s, tref):
        s.tref = tref; s.k = 1; s.up = 0; s.dn = 0; s.u = (-1.0, 0.0, 0.0); s.d = (-1.0, 0.0, 0.0); s.trst = math.inf
        s.cnt = 0; s.nev = 0; s.ncross = 0; s.slips = 0; s.ref_edges = []; s.div_edges = []
    @staticmethod
    def lev(r, t):
        x = (t - r[0]) / TR
        return r[1] if x <= 0 else (r[2] if x >= 1 else r[1] + (r[2] - r[1]) * x)
    def icp(s, t): return ICP * (s.lev(s.u, t) - s.lev(s.d, t))
    def next_corner(s, t):
        lim = t * (1 + 1e-13) + 1e-18
        return min(x for x in (s.k * s.tref, s.trst, s.u[0] + TR, s.d[0] + TR, math.inf) if x > lim)
    def _chk(s, t):
        if s.up and s.dn and s.trst == math.inf: s.trst = t + TRST
    def at_corner(s, t):
        if t == s.k * s.tref:
            s.k += 1; s.nev += 1; s.ref_edges.append(t)
            if s.up: s.slips += 1
            else: s.up = 1; s.u = (t, s.lev(s.u, t), 1.0)
            s._chk(t)
        if t == s.trst:
            s.trst = math.inf; s.nev += 1; s.up = 0; s.dn = 0; s.u = (t, s.lev(s.u, t), 0.0); s.d = (t, s.lev(s.d, t), 0.0)
    def div_edge(s, t):
        s.nev += 1; s.div_edges.append(t)
        if s.dn: s.slips += 1
        else: s.dn = 1; s.d = (t, s.lev(s.d, t), 1.0)
        s._chk(t)


class TranSys:
    kind = 'tran'; n = 4; ivc = 2; scale = np.array([0.5, 0.08, 1.0, 1.0]); mask = np.ones(4, bool)
    def __init__(s, dig): s.dig = dig; s.nev = 0
    def eval(s, y, t):
        v, iL, vc, v1 = y; C = Cv(vc); s.nev += 1; gl = (vc - v1) / R1
        Q = np.array([C * v, Lh * iL, C2 * vc, C1 * v1]); F = np.array([iL - G1 * v + G3 * v ** 3, -v, -s.dig.icp(t) + gl, -gl])
        Cm = np.array([[C, 0, dCv(vc) * v, 0], [0, Lh, 0, 0], [0, 0, C2, 0], [0, 0, 0, C1]])
        Gm = np.array([[-G1 + 3 * G3 * v * v, 1, 0, 0], [-1, 0, 0, 0], [0, 0, 1 / R1, -1 / R1], [0, 0, -1 / R1, 1 / R1]])
        return Q, F, Cm, Gm


class EnvSys:
    """unknowns: v (S samples), i (S samples), w (local frequency, Hz), phi (cycles), vc, v1"""
    kind = 'env'
    def __init__(s, dig, K=6, warped=True, ffix=None):
        S = s.S = 2 * K + 1; s.n = 2 * S + 4; s.ivc = 2 * S + 2; s.dig = dig; s.nev = 0; s.warped = warped; s.ffix = ffix
        tau = s.tau = np.arange(S) / S; k = np.arange(S); d = k[:, None] - k[None, :]; D = np.zeros((S, S)); m = d != 0
        D[m] = np.pi * (-1.0) ** d[m] / np.sin(np.pi * d[m] / S); s.D = D
        s.sn = np.sin(2 * np.pi * tau) * 2 / S; s.cs = np.cos(2 * np.pi * tau) * 2 / S
        s.scale = np.concatenate([np.full(S, 0.5), np.full(S, 0.08), [1e6, 1e-2, 1.0, 1.0]])
        s.mask = np.ones(s.n, bool); s.mask[2 * S] = False; s.tzp = None; s.kk = np.arange(1, K + 1)
    def eval(s, y, t):
        S = s.S; n = s.n; v = y[:S]; i = y[S:2 * S]; w = y[2 * S]; vc = y[2 * S + 2]; v1 = y[2 * S + 3]
        C = Cv(vc); dC = dCv(vc); D = s.D; s.nev += S; gl = (vc - v1) / R1; Dv = D @ v; Di = D @ i; I = np.arange(S)
        Q = np.zeros(n); F = np.zeros(n); Cm = np.zeros((n, n)); Gm = np.zeros((n, n))
        Q[:S] = C * v; Q[S:2 * S] = Lh * i; Q[2 * S + 1] = y[2 * S + 1]; Q[2 * S + 2] = C2 * vc; Q[2 * S + 3] = C1 * v1
        F[:S] = w * C * Dv + i - G1 * v + G3 * v ** 3; F[S:2 * S] = w * Lh * Di - v
        F[2 * S + 1] = -w; F[2 * S + 2] = -s.dig.icp(t) + gl; F[2 * S + 3] = -gl
        Cm[I, I] = C; Cm[I, 2 * S + 2] = dC * v; Cm[S + I, S + I] = Lh; Cm[2 * S + 1, 2 * S + 1] = 1; Cm[2 * S + 2, 2 * S + 2] = C2; Cm[2 * S + 3, 2 * S + 3] = C1
        Gm[:S, :S] = w * C * D; Gm[I, I] += -G1 + 3 * G3 * v * v; Gm[I, S + I] = 1; Gm[:S, 2 * S] = C * Dv; Gm[:S, 2 * S + 2] = w * dC * Dv
        Gm[S:2 * S, S:2 * S] = w * Lh * D; Gm[S + I, I] = -1; Gm[S:2 * S, 2 * S] = Lh * Di
        if s.warped: F[2 * S] = s.sn @ v; Gm[2 * S, :S] = s.sn
        else: F[2 * S] = (w - s.ffix) * 1e-9; Gm[2 * S, 2 * S] = 1e-9
        Gm[2 * S + 1, 2 * S] = -1; Gm[2 * S + 2, 2 * S + 2] = 1 / R1; Gm[2 * S + 2, 2 * S + 3] = -1 / R1; Gm[2 * S + 3, 2 * S + 2] = -1 / R1; Gm[2 * S + 3, 2 * S + 3] = 1 / R1
        return Q, F, Cm, Gm
    def wave(s, v, tz):
        c = np.fft.rfft(v) / s.S; e = np.exp(2j * np.pi * s.kk * tz)
        return c[0].real + 2 * (c[1:] * e).real.sum(), 2 * (c[1:] * e * 2j * np.pi * s.kk).real.sum()
    def tauz(s, y, prev):
        """location of the rising zero crossing of v on the tau axis, unwrapped against `prev`"""
        v = y[:s.S]; th = math.atan2(s.sn @ v, s.cs @ v); tz = th / (2 * math.pi) - 0.25
        for _ in range(4):
            f, df = s.wave(v, tz); tz -= f / df
        return tz if prev is None else tz + round(prev - tz)
    def G(s, y, prev): return y[2 * s.S + 1] - s.tauz(y, prev)


class PhaseSys:
    """D6 quasi-static phase macromodel: unknowns phi, vc, v1; f(vc) and tau_z(vc) from tabulated HB solves"""
    kind = 'env'; n = 3; ivc = 1; scale = np.array([1e-2, 1.0, 1.0]); mask = np.ones(3, bool)
    def __init__(s, dig, pf, pz): s.dig = dig; s.pf = pf; s.dpf = np.polyder(pf); s.pz = pz; s.nev = 0; s.nlook = 0
    def eval(s, y, t):
        ph, vc, v1 = y; gl = (vc - v1) / R1; s.nlook += 1
        Q = np.array([ph, C2 * vc, C1 * v1]); F = np.array([-np.polyval(s.pf, vc), -s.dig.icp(t) + gl, -gl])
        Cm = np.diag([1.0, C2, C1]); Gm = np.array([[0, -np.polyval(s.dpf, vc), 0], [0, 1 / R1, -1 / R1], [0, -1 / R1, 1 / R1]])
        return Q, F, Cm, Gm
    def G(s, y, prev): return y[0] - np.polyval(s.pz, y[1])


def hb_solve(vc, K=6, guess=None):
    es = EnvSys(Dig(1.0), K); S = es.S; y = np.zeros(es.n); y[2 * S + 2] = y[2 * S + 3] = vc
    if guess is None:
        f = 1 / (2 * math.pi * math.sqrt(Lh * Cv(vc))); A = math.sqrt(4 * G1 / (3 * G3))
        y[:S] = A * np.cos(2 * np.pi * es.tau); y[S:2 * S] = A * np.sin(2 * np.pi * es.tau) / (2 * math.pi * f * Lh); y[2 * S] = f
    else: y[:2 * S + 1] = guess
    m = 2 * S + 1; sc = es.scale[:m]
    for it in range(40):
        _, F, _, Gm = es.eval(y, 0.0); J = Gm[:m, :m] * sc[None, :]; rs = np.abs(J).max(1)
        d = -np.linalg.solve(J / rs[:, None], F[:m] / rs) * sc; y[:m] += d
        if np.all(np.abs(d) <= 1e-12 * sc * 1e3): break
    return y, es, (it + 1) * S


def solve_stage(sysm, yg, t, a, cst, st):
    """Newton for F(y,t) + a Q(y) + cst = 0; returns the last evaluated iterate with its Q and F"""
    y = yg.copy(); sc = sysm.scale
    for k in range(1, 26):
        Q, F, Cm, Gm = sysm.eval(y, t); st['nit'] += 1
        J = (Gm + a * Cm) * sc[None, :]; rs = np.abs(J).max(1); rs[rs == 0] = 1.0
        try: d = -np.linalg.solve(J / rs[:, None], (F + a * Q + cst) / rs) * sc
        except np.linalg.LinAlgError: return None
        if not np.all(np.isfinite(d)): return None
        if k >= 2 and np.all(np.abs(d) <= st['ntol'] * sc): return y, Q, F, Cm
        y = y + d
    return None


def qroot(t0, tg, t1, g0, gg, g1):
    """first root in (t0, t1] of the quadratic through three points (g0 < 0 <= g1)"""
    a2 = ((g1 - g0) / (t1 - t0) - (gg - g0) / (tg - t0)) / (t1 - tg); a1 = (gg - g0) / (tg - t0) - a2 * (tg - t0)
    if abs(a2) * (t1 - t0) ** 2 < 1e-14 * max(abs(g0), abs(g1), 1e-300): return t0 - g0 / a1
    disc = a1 * a1 - 4 * a2 * g0; r = math.sqrt(max(disc, 0.0)); x = [(-a1 + r) / (2 * a2), (-a1 - r) / (2 * a2)]
    x = [z for z in x if -1e-12 * (t1 - t0) <= z <= (t1 - t0) * (1 + 1e-12)]
    return t0 + (min(x) if x else (t1 - t0) * (-g0) / (g1 - g0))


def qinterp(t0, tg, t1, y0, yg, y1, t):
    l0 = (t - tg) * (t - t1) / ((t0 - tg) * (t0 - t1)); lg = (t - t0) * (t - t1) / ((tg - t0) * (tg - t1)); l1 = (t - t0) * (t - tg) / ((t1 - t0) * (t1 - tg))
    return l0 * y0 + lg * yg + l1 * y1


def run(sysm, dig, y0, tstop, rt, mode, hmax, h0, ttol=1e-12):
    st = dict(steps=0, rej=0, erej=0, nit=0, fail=0, ntol=1e-2 * rt, trunc=0); t = 0.0; y = y0.copy(); env = sysm.kind == 'env'
    Q, F, _, _ = sysm.eval(y, t); iq = -F; sysm.nev = 0; H = [(t, y.copy())]; h = h0; hreg = h0; be = False
    rt_ = [0.0]; rv = [y[sysm.ivc]]; sc = sysm.scale; mk = sysm.mask; target = NDIV; g0 = sysm.G(y, None) if env else y[0]
    if env: sysm.tzp = y[sysm.n - 3] - g0 if sysm.n > 3 else None
    tzp = (y[2 * sysm.S + 1] - g0) if (env and hasattr(sysm, 'S')) else None
    while t < tstop * (1 - 1e-12):
        tc = min(dig.next_corner(t), tstop); h = min(h, hmax)
        land = (t + h >= tc * (1 - 1e-13)) or (tc - t - h < 0.05 * h)
        if land: h = tc - t; t1 = tc
        else: t1 = t + h
        yg = y if len(H) < 2 else y + (y - H[-2][1]) * (h / (t - H[-2][0]))
        if mode == 'T':
            r = solve_stage(sysm, yg, t1, 1 / h, -Q / h, st) if be else solve_stage(sysm, yg, t1, 2 / h, -(2 / h) * Q - iq, st)
        else:
            tg = t + GAM * h; a = 2 / (GAM * h); rg = solve_stage(sysm, y + (yg - y) * GAM, tg, a, -a * Q - iq, st)
            r = None if rg is None else solve_stage(sysm, yg, t1, BC1 / h, (-BCG * rg[1] + BC0 * Q) / h, st)
        if r is None:
            st['fail'] += 1; h /= 4
            if h < 1e-20: raise RuntimeError('step too small')
            continue
        y1, Q1, F1, Cm1 = r; ratio = 0.0
        if mode == 'T':
            if len(H) >= 3 and not be:
                (ta, ya), (tb, yb), (tc_, yc) = H[-3:]
                d1 = (yb - ya) / (tb - ta); d2 = (yc - yb) / (tc_ - tb); d3 = (y1 - yc) / (t1 - tc_)
                dd3 = ((d3 - d2) / (t1 - tb) - (d2 - d1) / (tc_ - ta)) / (t1 - ta)
                ratio = np.max((0.5 * h ** 3 * np.abs(dd3) / (TRTOL * rt * sc))[mk])
        else:
            est = 2 * KG * h * (iq / GAM + rg[2] / (GAM * (1 - GAM)) - F1 / (1 - GAM)); cd = np.abs(np.diag(Cm1))
            ok = mk & (cd > 0); ratio = np.max(np.abs(est[ok]) / cd[ok] / (TRTOL * rt * sc[ok]))
        if ratio > 1: st['rej'] += 1; h *= max(0.25, 0.9 * ratio ** (-1 / 3)); continue
        # ---------------------------------------------------------------- events
        ev = None
        if env:
            g1 = sysm.G(y1, tzp)
            if g1 >= target: gg = sysm.G(rg[0], tzp); ev = (g0 - target, gg - target, g1 - target)
        else:
            g1 = y1[0]
            if g0 < 0 <= g1:
                if (dig.cnt + 1) % NDIV == 0: ev = (g0, rg[0][0] if mode == 'B' else None, g1)
                else: dig.cnt += 1; dig.ncross += 1
        if ev is not None and mode == 'B':
            te = qroot(t, tg, t1, *ev); te = min(max(te, t + 1e-18), t1); ye = qinterp(t, tg, t1, y, rg[0], y1, te)
            if not env: ye[0] = max(ye[0], 0.0)
            Qe, Fe, _, _ = sysm.eval(ye, te); t = te; y = ye; Q = Qe; iq = -Fe; st['steps'] += 1; st['trunc'] += 1
            dig.cnt += NDIV if env else 1; dig.ncross += 1; dig.div_edge(te); target += NDIV if env else 0
            if env: g0 = sysm.G(y, tzp); tzp = y[0 if sysm.n == 3 else 2 * sysm.S + 1] - g0
            else: g0 = y[0]
            H = [(t, y.copy())]; rt_.append(t); rv.append(y[sysm.ivc]); continue
        if ev is not None:                                   # incumbent: reject and land inside ttol
            te = t + h * (-ev[0]) / (ev[2] - ev[0])
            if t1 - te > ttol: st['erej'] += 1; h = (te - t) + 0.5 * ttol; continue
            dig.cnt += 1; dig.ncross += 1
        if mode == 'B': rt_.append(tg); rv.append(rg[0][sysm.ivc])
        t = t1; y = y1; Q = Q1; iq = -F1; st['steps'] += 1; H.append((t, y.copy())); H = H[-3:]; rt_.append(t); rv.append(y[sysm.ivc])
        if env: tzp = y[0 if sysm.n == 3 else 2 * sysm.S + 1] - g1
        g0 = g1; corner = land
        if ev is not None: dig.div_edge(t); corner = True
        if land: dig.at_corner(tc)
        if mode == 'T':
            if be: be = False; h *= 2
            elif corner: H = [(t, y.copy())]; be = True; h = hreg / 10
            else: hreg = h; h *= 2.0 if len(H) < 3 else min(2.0, 0.9 * max(ratio, 1e-9) ** (-1 / 3))
        else:
            if corner: H = [(t, y.copy())]; h = max(h, hreg)
            else: hreg = h
            h *= min(2.0, 0.9 * max(ratio, 1e-9) ** (-1 / 3))
    st.update(nev=sysm.nev, ndig=dig.nev + dig.ncross - len(dig.div_edges), t=np.array(rt_), vc=np.array(rv))
    return st


def reference(tref, tstop, y0, dts=10e-12):
    dig = Dig(tref); t = 0.0; y = np.array(y0, float); cnt = 0; ts = [0.0]; vs = [y[2]]; nseg = 0
    def rhs(tt, yy):
        v, iL, vc, v1 = yy; dvc = (dig.icp(tt) - (vc - v1) / R1) / C2
        return [(-iL + G1 * v - G3 * v ** 3 - v * dCv(vc) * dvc) / Cv(vc), v / Lh, dvc, (vc - v1) / R1 / C1]
    ev = lambda tt, yy: yy[0]
    ev.direction = 1
    while t < tstop * (1 - 1e-12):
        tc = min(dig.next_corner(t), tstop); nseg += 1
        sol = solve_ivp(rhs, (t, tc), y, method='DOP853', rtol=1e-10, atol=[1e-12, 1e-13, 1e-12, 1e-12], events=ev, dense_output=True)
        hit = None
        for x in sol.t_events[0]:
            if x <= t + 1e-14: continue
            cnt += 1
            if cnt % NDIV == 0: hit = x; break
        tend = hit if hit is not None else tc
        grid = np.arange(math.floor(t / dts) + 1, math.ceil(tend / dts)) * dts
        if len(grid): ts.extend(grid); vs.extend(sol.sol(grid)[2])
        y = sol.sol(tend) if hit is not None else sol.y[:, -1]; t = tend; ts.append(t); vs.append(y[2])
        if hit is not None: y[0] = max(y[0], 0.0); dig.div_edge(t)
        else: dig.at_corner(t)
    return np.array(ts), np.array(vs), dig, nseg


def metrics(st, dig, rts, rvs, rdig, tref):
    e = np.abs(st['vc'] - np.interp(st['t'], rts, rvs)); vend = rvs[-1]; out = dict(emax=e.max(), erms=math.sqrt(np.mean(e ** 2)))
    late = st['t'] > 0.75 * st['t'][-1]; out['elock'] = e[late].max()
    bad = np.flatnonzero(np.abs(st['vc'] - vend) > 1e-3); out['tlock'] = st['t'][min(bad[-1] + 1, len(st['t']) - 1)] if len(bad) else 0.0
    d = np.array(dig.div_edges); rd = np.array(rdig.div_edges); m = min(len(d), len(rd))
    out['dph'] = (d[-1] - rd[len(d) - 1]) if len(d) <= len(rd) else float('nan'); out['nd'] = len(d) - len(rd)
    out['per'] = (d[-1] - d[-6]) / (5 * NDIV) - tref / NDIV; out['slips'] = dig.slips
    return out


if __name__ == '__main__':
    tstop = float(sys.argv[1]) * 1e-6 if len(sys.argv) > 1 else 2e-6
    meths = sys.argv[2].split(',') if len(sys.argv) > 2 else ['T', 'B', 'EU', 'EW', 'PM']
    rts_ = [float(x) for x in sys.argv[3].split(',')] if len(sys.argv) > 3 else [1e-3, 1e-4, 1e-5]
    K = 6; yh, es, _ = hb_solve(VC0, K); S = es.S; f1 = yh[2 * S]; tz0 = es.tauz(yh, None); tref = NDIV / (f1 * STEP)
    v0, _ = es.wave(yh[:S], tz0); i0, _ = es.wave(yh[S:2 * S], tz0); ytr = np.array([max(v0, 0.0), i0, VC0, VC0])
    print(f"# config {CFG}: R1={R1:g} C1={C1:g} C2={C2:g} ICP={ICP:g}; VCO at vc={VC0}: f={f1/1e9:.6f} GHz, amplitude {np.abs(yh[:S]).max():.4f} V, tau_z={tz0:.5f}; N={NDIV}; reference steps x{STEP}: T_ref={tref*1e9:.4f} ns; tstop={tstop*1e6:g} us = {tstop/tref:.0f} ref cycles")
    import pickle
    fn = os.path.join(os.path.dirname(os.path.abspath(__file__)), f"pllref_{CFG}_{NDIV}_{tstop*1e9:.0f}.pkl"); t0 = time.process_time()
    if os.path.exists(fn): rts, rvs, rdig, nseg = pickle.load(open(fn, 'rb'))
    else: rts, rvs, rdig, nseg = reference(tref, tstop, ytr); pickle.dump((rts, rvs, rdig, nseg), open(fn, 'wb'))
    cpu = time.process_time() - t0
    bad = np.flatnonzero(np.abs(rvs - rvs[-1]) > 1e-3); tl = rts[bad[-1]] if len(bad) else 0.0
    rd = np.array(rdig.div_edges); rr = np.array(rdig.ref_edges)
    print(f"# reference: {nseg} segments, {len(rr)} ref edges, {len(rd)} div edges, {rdig.slips} cycle slips, vc {VC0} -> {rvs[-1]:.5f} V (max {rvs.max():.4f}), within 1 mV after {tl*1e9:.1f} ns ({tl/tref:.1f} ref cycles), locked period err {((rd[-1]-rd[-6])/(5*NDIV)-tref/NDIV)*1e15:.3f} fs, div-ref offset {(rd[-1]-rr[np.argmin(np.abs(rr-rd[-1]))])*1e12:.3f} ps  [{cpu:.1f} s]")
    print("meth  rt      steps  lte-rej ev-rej trunc  newton   n   unk-solves  vco-evals  dig-ev | vc err max/rms/locked (mV) | lock(ns) slips d(div edges) last-edge shift(ps) period err(fs) | cpu")
    tab = None
    for mth in meths:
        for rt in rts_:
            dig = Dig(tref); t0 = time.process_time(); extra = 0
            try:
                if mth in ('T', 'B'): sm = TranSys(dig); st = run(sm, dig, ytr, tstop, rt, mth, 1 / f1 / 8, 1e-12)
                elif mth in ('EW', 'EU'):
                    sm = EnvSys(dig, K, warped=(mth == 'EW'), ffix=NDIV / tref); y0 = np.concatenate([yh[:2 * S + 1], [tz0, VC0, VC0]])
                    if mth == 'EU': y0[2 * S] = sm.ffix
                    st = run(sm, dig, y0, tstop, rt, 'B', tref / 2, 1e-10)
                else:
                    if tab is None:
                        vg = np.linspace(0.35, 1.15, 9); fs = []; zs = []; ne = 0; g = None
                        for vv in vg:
                            yy, e2, n2 = hb_solve(vv, K, g); g = yy[:2 * S + 1].copy(); fs.append(yy[2 * S]); zs.append(e2.tauz(yy, tz0)); ne += n2
                        tab = (np.polyfit(vg, fs, 6), np.polyfit(vg, zs, 4), ne)
                    sm = PhaseSys(dig, tab[0], tab[1]); extra = tab[2]; st = run(sm, dig, np.array([tz0, VC0, VC0]), tstop, rt, 'B', tref / 2, 1e-10)
            except RuntimeError as ex:
                print(f"{mth:4s} {rt:7.0e} FAILED: {ex}"); continue
            cpu = time.process_time() - t0; m = metrics(st, dig, rts, rvs, rdig, tref)
            print(f"{mth:4s} {rt:7.0e} {st['steps']:7d} {st['rej']:6d} {st['erej']:6d} {st['trunc']:5d} {st['nit']:8d} {sm.n:3d} {st['nit']*sm.n:11d} {st['nev']+extra:10d} {st['ndig']:7d} | {m['emax']*1e3:8.3f} {m['erms']*1e3:8.3f} {m['elock']*1e3:8.4f} | {m['tlock']*1e9:8.1f} {m['slips']:3d} {m['nd']:+3d} {m['dph']*1e12:10.3f} {m['per']*1e15:10.3f} | {cpu:.1f}")
