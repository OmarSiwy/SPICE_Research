#!/usr/bin/env python3
"""s4_mixed.py -- the analog/digital boundary as the gate count grows.

Digital: N flip-flops + 4N random 2-input gates (8 levels) clocked by an ANALOG clock (an RC-filtered
100 MHz cosine, so the edge is a threshold crossing the solver must find).  M = 1.5 sqrt(N) + 2 of the
flops drive D2A pins: a 100 ps ramp through 1 kOhm into a 0.5 pF node with a cubic load and 10 kOhm
neighbour coupling.  Pin j toggles (probability 1/2 per clock) at  t_clk + 50 ps + W j/(M-1): W is the
skew window.  The first M/4 analog nodes are sensed by A2D thresholds (0.45/0.55 V); each crossing
wakes asynchronous logic that toggles an 'ack' pin 150 ps later.  So every clock gives 1 + ~M/8 state
events (unknown in advance) and ~M/2 + M/8 ramps (2 corners each, known once the event is delivered).

Strategies
  A   incumbent: trapezoid, restart after every breakpoint (backward Euler, step cut to a tenth);
      a late crossing is rejected and landed at crossing + ttol/2 (VerA's patched bridge, ttol = 2 ps);
      every ramp corner is a breakpoint (corners closer than ttol land once)
  B   round 2's B5: TR-BDF2, no restart; a crossing is located on the step's Hermite interpolant and
      the step is truncated there (state from the interpolant, one residual evaluation); corners clipped
  C1  B + lookahead: a located event truncates the step only if its earliest analog consequence
      (its minimum response delay) falls inside the step; several crossings of one step are consumed together
  C2  C1 + charge-exact ramps: only the first corner of a cluster of overlapping ramps is clipped; inside
      the cluster the PWL sources enter each stage through their exact integrals
Digital cost per clock is counted separately: levelized (every gate) against event-driven (changed cone).
usage: s4_mixed.py N [W=100e-12] [nclk=8]
"""
import sys, time, bisect
import numpy as np
from scipy.linalg import solve_banded

GAM = 2.0 - np.sqrt(2.0); KG = (-3 * GAM**2 + 4 * GAM - 2) / (12 * (2 - GAM))
WQ = 1 / (2 * (2 - GAM)); W1 = (1 - GAM) / (2 - GAM)
R, G3, GC, FCLK, TRISE, DR = 1e3, 1e-4, 1e-4, 1e8, 100e-12, 150e-12


class Sim:
    def __init__(s, N, W, nclk, seed=0):
        rng = np.random.default_rng(seed)
        s.M = M = int(round(1.5 * np.sqrt(N))) + 2; s.Ka = Ka = max(1, M // 4); s.n = n = M + Ka + 1; s.no = M + Ka
        s.C = np.full(n, 0.5e-12); s.C[-1] = 0.1e-12
        s.d = 50e-12 + W * np.arange(M) / max(M - 1, 1)
        s.tog = rng.random((nclk + 2, M)) < 0.5
        s.tend = nclk / FCLK
        s.deg = np.zeros(n); s.deg[:s.no] = 2; s.deg[0] = 1; s.deg[s.no - 1] = 1
        s.reset()

    def reset(s):
        no = s.no
        s.frm = np.zeros(no); s.to = np.zeros(no); s.r0 = np.full(no, -1.0); s.r1 = np.full(no, -0.5)
        s.outbit = np.zeros(s.M, bool); s.sb = np.zeros(s.Ka, bool); s.cb = False; s.kclk = 0

    def lvl(s, t):
        return s.frm + (s.to - s.frm) * np.clip((t - s.r0) / (s.r1 - s.r0), 0.0, 1.0)

    def lint(s, a, b):
        def P(t):
            u = np.clip((t - s.r0) / (s.r1 - s.r0), 0.0, 1.0)
            return s.frm * t + (s.to - s.frm) * ((s.r1 - s.r0) * u * u / 2 + np.maximum(t - s.r1, 0.0))
        return (P(b) - P(a)) / (b - a)

    def vs(s, t):
        return 0.5 - 0.5 * np.cos(2 * np.pi * FCLK * t)

    def F(s, x, src):
        no = s.no; f = (src - x) / R
        v = x[:no]; f[:no] -= G3 * v**3
        f[1:no] += GC * (v[:-1] - v[1:]); f[:no - 1] += GC * (v[1:] - v[:-1])
        return f

    def solve(s, alpha, rhs, src, xg, st):
        """solve  C alpha x - F(x) = rhs  by Newton (tridiagonal)."""
        n, no = s.n, s.no; x = xg.copy()
        for it in range(12):
            res = s.C * alpha * x - s.F(x, src) - rhs
            ab = np.zeros((3, n))
            ab[1] = s.C * alpha + 1 / R + GC * s.deg; ab[1, :no] += 3 * G3 * x[:no]**2
            ab[0, 1:no] = -GC; ab[2, :no - 1] = -GC
            dx = solve_banded((1, 1), ab, -res); x += dx; st['newton'] += 1
            if np.abs(dx).max() < 1e-9:
                break
        return x

    def srcv(s, t):
        return np.append(s.lvl(t), s.vs(t))

    def step(s, kind, t, h, x, xd, hist, st):
        C = s.C
        if kind == 'be':
            x1 = s.solve(1 / h, C * x / h, s.srcv(t + h), x, st)
            return x1, s.F(x1, s.srcv(t + h)) / C, None
        if kind == 'trap':
            x1 = s.solve(2 / h, C * (2 / h * x + xd), s.srcv(t + h), x + h * xd, st)
            xd1 = 2 / h * (x1 - x) - xd
            tp, xdp = hist; hp = t - tp
            return x1, xd1, h**3 / 12 * 2 * ((xd1 - xd) / h - (xd - xdp) / hp) / (h + hp)
        tg = t + GAM * h; a = 2 / (GAM * h)
        sg = s.srcv(tg); s1 = s.srcv(t + h)
        if kind == 'trbdf2x':                                    # charge-exact PWL sources
            b0 = s.lvl(t); mg = s.lint(t, tg); mh = s.lint(t, t + h)
            bg = 2 * mg - b0; b1 = (mh - WQ * (b0 + bg)) / W1
            sge = np.append(bg, sg[-1]); s1e = np.append(b1, s1[-1])
        else:
            sge, s1e = sg, s1
        xg = s.solve(a, C * (a * x + xd), sge, x + GAM * h * xd, st)
        x1 = s.solve(a, C / h * (xg / (GAM * (1 - GAM)) - x * (1 - GAM) / GAM), s1e, xg, st)
        xdg = s.F(xg, sg) / C; xd1 = s.F(x1, s1) / C
        return x1, xd1, 2 * KG * h * (xd / GAM - xdg / (GAM * (1 - GAM)) + xd1 / (1 - GAM))


def herm(u, h, x0, xd0, x1, xd1):
    return ((2 * u**3 - 3 * u**2 + 1) * x0 + (u**3 - 2 * u**2 + u) * h * xd0 + (-2 * u**3 + 3 * u**2) * x1 + (u**3 - u**2) * h * xd1)


def run(s, strat, rt, at, ttol=2e-12, tprobe=None):
    s.reset(); n, M, Ka, ck = s.n, s.M, s.Ka, s.n - 1
    st = dict(acc=0, rej_lte=0, rej_ev=0, newton=0, eng=0, land=0, trunc=0, ev=0, clk_t=[], ack=0)
    t = 0.0; x = np.zeros(n); xd = s.F(x, s.srcv(0.0)) / s.C
    tp = np.full(n, -1e-12); xdp = xd.copy(); h = 1e-12; restart = (strat == 'A')
    bps = [s.tend]; engbp = set(); cluster_end = -1.0
    pv = np.zeros((len(tprobe), n)) if tprobe is not None else None; ip = 0

    def add_bp(tb, engine):
        i = bisect.bisect_left(bps, tb)
        for j in (i - 1, i):
            if 0 <= j < len(bps) and abs(bps[j] - tb) <= ttol:
                if engine:
                    engbp.add(bps[j])
                return bps[j]
        bps.insert(i, tb)
        if engine:
            engbp.add(tb)
        return tb

    def arm(j, t0, level):
        nonlocal cluster_end
        if strat == 'C2':
            if t0 > cluster_end:
                add_bp(t0, False)
            cluster_end = max(cluster_end, t0 + TRISE)
        else:
            tq = add_bp(t0, True)
            if strat == 'A':
                t0 = tq                                         # outputs closer than ttol land (and start) once
            add_bp(t0 + TRISE, False)
        s.frm[j] = s.to[j]; s.to[j] = level; s.r0[j] = t0; s.r1[j] = t0 + TRISE

    def deliver(kind, j, te):
        st['ev'] += 1
        if kind == 'clk':
            s.cb = True; st['clk_t'].append(te); k = s.kclk; s.kclk += 1; cons = np.inf
            for jj in np.flatnonzero(s.tog[k]):
                s.outbit[jj] ^= True; arm(jj, te + s.d[jj], float(s.outbit[jj])); cons = min(cons, te + s.d[jj])
            return cons
        s.sb[j] ^= True; st['ack'] += 1
        arm(M + j, te + DR, float(s.sb[j])); return te + DR

    while t < s.tend * (1 - 1e-12):
        while bps and bps[0] <= t * (1 + 1e-12) + 1e-18:
            bps.pop(0)
        hb = bps[0] - t
        h = min(h, hb); onbp = h >= hb * (1 - 1e-9)
        kind = ('be' if restart else 'trap') if strat == 'A' else ('trbdf2x' if strat == 'C2' else 'trbdf2')
        x1, xd1, lte = s.step(kind, t, h, x, xd, (tp, xdp), st)
        if lte is None:
            r = 0.1
        else:
            r = np.max(np.abs(lte) / (rt * np.maximum(np.abs(x), np.abs(x1)) + at))
            if r > 1:
                st['rej_lte'] += 1; h *= max(0.2, 0.9 * r ** (-1 / 3)); continue
        # ---- threshold crossings of this step
        cr = []
        if not s.cb and x1[ck] >= 0.5:
            cr.append(('clk', ck, 0.5))
        if s.cb and x1[ck] <= 0.4:
            s.cb = False
        v1 = x1[:Ka]
        for j in np.flatnonzero((~s.sb & (v1 >= 0.55)) | (s.sb & (v1 <= 0.45))):
            cr.append(('sense', int(j), 0.45 if s.sb[j] else 0.55))
        tn = t + h; xn, xdn = x1, xd1
        if cr and strat == 'A':
            tc = [t + h * (th - x[j]) / (x1[j] - x[j]) for _, j, th in cr]
            st['eng'] += 1                                      # the engine runs at this candidate point
            if tn - min(tc) > ttol:
                st['rej_ev'] += 1; h = (min(tc) - t) + ttol / 2; continue
            for kd, j, th in cr:
                deliver(kd, j, tn)
        elif cr:
            tc = []
            for _, j, th in cr:                                 # root of the cubic interpolant, no solve
                lo, hi = 0.0, 1.0; flo = x[j] - th
                for _ in range(45):
                    mid = 0.5 * (lo + hi); fm = herm(mid, h, x[j], xd[j], x1[j], xd1[j]) - th
                    if (fm > 0) == (flo > 0):
                        lo = mid
                    else:
                        hi = mid
                tc.append(t + 0.5 * (lo + hi) * h)
            order = np.argsort(tc); horizon = np.inf
            if strat == 'B':
                t0e = tc[order[0]]
                for i in order:
                    if tc[i] - t0e <= ttol:
                        deliver(cr[i][0], cr[i][1], tc[i])
                st['eng'] += 1; horizon = t0e
            else:
                for i in order:
                    if tc[i] < horizon:
                        horizon = min(horizon, deliver(cr[i][0], cr[i][1], tc[i])); st['eng'] += 1
            if horizon < tn * (1 - 1e-12):
                u = (horizon - t) / h; tn = horizon
                xn = herm(u, h, x, xd, x1, xd1); xdn = s.F(xn, s.srcv(tn)) / s.C; st['trunc'] += 1; onbp = False
        # ---- accept
        if pv is not None:
            while ip < len(tprobe) and tprobe[ip] <= tn:
                pv[ip] = herm((tprobe[ip] - t) / h, h, x, xd, x1, xd1); ip += 1
        st['acc'] += 1
        tp = np.full(n, t); xdp = xd; t = tn; x = xn; xd = xdn
        if onbp:
            st['land'] += 1
            b = bps[0]
            if b in engbp and strat in ('A', 'B'):
                st['eng'] += 1                                  # a due digital event: the engine runs at the landing
            engbp.discard(b)
            if strat == 'A':
                restart = True
                while bps and bps[0] <= t * (1 + 1e-12) + 1e-18:
                    bps.pop(0)
                h = 0.1 * min(h, bps[0] - t if bps else h); continue
        restart = False
        h *= min(2.0, max(0.2, 0.9 * r ** (-1 / 3)))
    return st, pv


def logic_cost(N, nclk=64, p_en=0.1, seed=1):
    """N flops + 4N random 2-input gates in 8 levels; returns gates per clock, levelized and event-driven."""
    rng = np.random.default_rng(seed); G = 4 * N; per = G // 8
    a = np.empty(G, int); b = np.empty(G, int); op = rng.integers(0, 4, G)
    for l in range(8):
        hi = N + l * per; sl = slice(l * per, (l + 1) * per)
        a[sl] = rng.integers(max(0, hi - 2 * per - N), hi, per); b[sl] = rng.integers(0, hi, per)
    dsrc = N + rng.integers(G - 2 * per, G, N)
    val = np.zeros(N + G, bool); val[:N] = rng.random(N) < 0.5
    evd = 0; tog = 0

    def settle(val):
        for l in range(8):
            sl = slice(N + l * per, N + (l + 1) * per); gs = slice(l * per, (l + 1) * per)
            va, vb, o = val[a[gs]], val[b[gs]], op[gs]
            val[sl] = np.where(o == 0, va & vb, np.where(o == 1, va | vb, np.where(o == 2, va ^ vb, ~(va & vb))))
    settle(val)
    for k in range(nclk):
        old = val.copy()
        en = rng.random(N) < p_en
        val[:N] = np.where(en, old[dsrc], old[:N])
        ch = np.zeros(N + G, bool); ch[:N] = val[:N] != old[:N]; tog += ch[:N].sum()
        settle(val)
        for l in range(8):
            sl = slice(N + l * per, N + (l + 1) * per); gs = slice(l * per, (l + 1) * per)
            touched = ch[a[gs]] | ch[b[gs]]; evd += touched.sum()
            ch[sl] = val[sl] != old[sl]
    return G, evd / nclk, tog / nclk


if __name__ == '__main__':
    N = int(sys.argv[1]); W = float(sys.argv[2]) if len(sys.argv) > 2 else 100e-12
    nclk = int(sys.argv[3]) if len(sys.argv) > 3 else 8
    s = Sim(N, W, nclk); tprobe = np.arange(1, int(s.tend / 0.25e-9)) * 0.25e-9
    G, evd, tog = logic_cost(N)
    t0 = time.process_time()
    ref, pref = run(s, 'C1', 3e-6, 3e-7, ttol=1e-15, tprobe=tprobe)
    cref = np.array(ref['clk_t'])
    print(f"# N={N} flops, {G} gates, M={s.M} D2A pins, {s.Ka} A2D-sensed nodes, {s.n} analog unknowns, skew window W={W*1e12:.0f} ps, {nclk} clocks, reltol 1e-3")
    print(f"# digital cost per clock: levelized {G} gate evaluations ({(G+63)//64} 64-bit words if 64 lanes share one pass); event-driven {evd:.0f} (activity {evd/G:.3f}); {tog:.1f} flops toggle")
    print(f"# reference (C1 at reltol 3e-6): {ref['acc']} steps, {ref['ev']} events ({len(cref)} clock, {ref['ack']} sense), cpu {time.process_time()-t0:.1f}s")
    print("strat  accepted rej_lte rej_event newton  engine_runs landings trunc  events  steps/event  max_err(V)  clk_time_err(ps)  cpu")
    for strat in ('A', 'B', 'C1', 'C2'):
        t0 = time.process_time(); st, pv = run(s, strat, 1e-3, 1e-4, tprobe=tprobe)
        err = np.abs(pv - pref)[:, :s.no].max(); ct = np.array(st['clk_t']); m = min(len(ct), len(cref))
        print(f"{strat:5s} {st['acc']:8d} {st['rej_lte']:7d} {st['rej_ev']:8d} {st['newton']:7d} {st['eng']:11d} {st['land']:8d} {st['trunc']:5d} {st['ev']:7d} {st['acc']/max(st['ev'],1):10.1f}   {err:.3e}   {np.abs(ct[:m]-cref[:m]).max()*1e12:8.3f}      {time.process_time()-t0:5.1f}")
