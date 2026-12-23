"""E2: delta-anchored f32 device evaluation vs direct f32 vs f64, on the shared example (BE transient, tone A=0.2).
The Jacobian is f64 in all variants so that only the residual/charge precision differs.
Run: python3 -I e2_delta_f32.py
"""
import sys
sys.path.insert(0, '/home/claude/work/experiments')
import numpy as np
from shared import *

f32 = np.float32
P = P0
x0, _ = dc_newton(1.0, P)
x0 = x0[0]
Tper = 1e-4
def u_of(t): return 1.0 + 0.2 * np.sin(2 * np.pi * t / Tper)

def ev64(x, u):
    f, q, G, C, aux = evaluate(x[None, :], u, P)
    return f[0], q[0], G[0], C[0]

def ev32_direct(x, u):
    """all device arithmetic in float32 (values only)"""
    vd, ve, vo, iL = [f32(v) for v in x]
    u = f32(u); k = f32(P['k']); lam = f32(P['lam']); one = f32(1)
    vov = u - f32(P['vth']); vds = vd
    if vov <= 0: ID = f32(0)
    elif vds >= vov: ID = f32(0.5) * k * vov * vov * (one + lam * vds)
    else: ID = k * (vov * vds - f32(0.5) * vds * vds) * (one + lam * vds)
    vt = f32(VT); IS = f32(P['IS'])
    IF = IS * (np.exp((vd - ve) / vt) - one); IR = IS * (np.exp((vd - f32(VDD)) / vt) - one)
    IB = IF / f32(P['bf']) + IR / f32(P['br']); IE = IF * (one + one / f32(P['bf'])) - IR
    f = np.array([(vd - f32(VDD)) / f32(P['RD']) + ID + IB, ve / f32(P['RE']) - IE + iL,
                  -iL + vo / f32(P['RL']), -(ve - vo) + f32(P['Rs']) * iL], dtype=f32)
    q = np.array([0, 0, f32(P['C0']) * (vo + f32(0.5) * f32(P['a']) * vo * vo), f32(P['L']) * iL], dtype=f32)
    return f.astype(float), q.astype(float)

class Anchor:
    """f64 anchor state; deltas evaluated in f32"""
    def __init__(self, x, u, branch64=False): self.branch64 = branch64; self.reanchor(x, u)
    def reanchor(self, x, u):
        self.x = x.copy(); self.u = u
        vd, ve = x[0], x[1]
        self.IFp = P['IS'] * np.exp((vd - ve) / VT)      # IF + IS
        self.IRp = P['IS'] * np.exp((vd - VDD) / VT)
        self.f = ev64(x, u)[0].copy()
    def region(self, vov, vds): return 0 if vov <= 0 else (1 if vds >= vov else 2)
    def delta(self, x, u):
        d = (x - self.x).astype(f32); du = f32(u - self.u)
        vov_a = f32(self.u - P['vth']); vds_a = f32(self.x[0]); k = f32(P['k']); lam = f32(P['lam']); one = f32(1); half = f32(0.5)
        dvov, dvds = du, d[0]
        ra = self.region(self.u - P['vth'], self.x[0]); rn = self.region(u - P['vth'], x[0])
        fallback = 0
        if ra != rn:
            fallback = 1
            pa = evaluate(self.x[None, :], self.u, P)[4]['ID'][0]; pn = evaluate(x[None, :], u, P)[4]['ID'][0]
            dID = f32(pn - pa)
        elif ra == 0: dID = f32(0)
        elif ra == 1:
            dID = half * k * ((f32(2) * vov_a * dvov + dvov * dvov) * (one + lam * (vds_a + dvds)) + vov_a * vov_a * lam * dvds)
        else:
            core_a = k * (vov_a * vds_a - half * vds_a * vds_a)
            dcore = k * (dvov * vds_a + vov_a * dvds + dvov * dvds - vds_a * dvds - half * dvds * dvds)
            dID = dcore * (one + lam * (vds_a + dvds)) + core_a * lam * dvds
        vt = f32(VT)
        dx64 = x - self.x
        dvbe = f32(dx64[0] - dx64[1]) if self.branch64 else (d[0] - d[1])
        dIF = f32(self.IFp) * np.expm1(dvbe / vt)
        dIR = f32(self.IRp) * np.expm1(d[0] / vt)
        dIB = dIF / f32(P['bf']) + dIR / f32(P['br']); dIE = dIF * (one + one / f32(P['bf'])) - dIR
        dq3 = f32(P['C0']) * d[2] * (one + f32(P['a']) * (f32(self.x[2]) + half * d[2]))
        if self.branch64:   # linear elements as an f64 product G_lin*dx; only nonlinear device deltas are f32
            df = np.array([dx64[0] / P['RD'] + float(dID) + float(dIB), dx64[1] / P['RE'] - float(dIE) + dx64[3],
                           -dx64[3] + dx64[2] / P['RL'], -(dx64[1] - dx64[2]) + P['Rs'] * dx64[3]])
            dq = np.array([0, 0, float(dq3), P['L'] * dx64[3]])
            return df, dq, (dIF, dIR), fallback
        df = np.array([d[0] / f32(P['RD']) + dID + dIB, d[1] / f32(P['RE']) - dIE + d[3],
                       -d[3] + d[2] / f32(P['RL']), -(d[1] - d[2]) + f32(P['Rs']) * d[3]], dtype=f32)
        dq = np.array([0, 0, dq3, f32(P['L']) * d[3]], dtype=f32)
        return df.astype(float), dq.astype(float), (dIF, dIR), fallback
    def accept(self, x, u, df, dI):
        self.x = x.copy(); self.u = u
        self.IFp += float(dI[0]); self.IRp += float(dI[1]); self.f = self.f + df

def run(h, nsteps, mode, K=0, branch64=False, reltol=1e-3, vntol=1e-6, abstol=1e-12, tight=False):
    x = x0.copy(); t = 0.0; u = u_of(0.0)
    traj = np.empty((nsteps + 1, 4)); traj[0] = x; qhist = np.empty(nsteps + 1)
    f, q, G, C = ev64(x, u); qhist[0] = q[2]
    if mode == 'direct': q32 = ev32_direct(x, u)[1]
    anc = Anchor(x, u, branch64); nit = 0; nfail = 0; nfb = 0; maxdrift = 0.0
    for n in range(1, nsteps + 1):
        t = n * h; u = u_of(t); xn = x.copy(); ok = False
        for it in range(25):
            f64v, q64v, G, C = ev64(xn, u)
            if mode == 'f64': r = (q64v - q) / h + f64v
            elif mode == 'direct':
                fv, qv = ev32_direct(xn, u); r = (qv - q32) / h + fv
            else:
                df, dq, dI, fb = anc.delta(xn, u); r = anc.f + df + dq / h
            dx = np.linalg.solve(C / h + G, -r)
            xn = xn + dx; nit += 1
            tol = (1e-12 * np.abs(xn) + 1e-15) if tight else reltol * np.abs(xn) + np.array([vntol, vntol, vntol, abstol])
            if np.all(np.abs(dx) <= tol): ok = True; break
        nfail += (not ok)
        x = xn; traj[n] = x
        if mode == 'f64': q = ev64(x, u)[1]; qhist[n] = q[2]
        elif mode == 'direct': q32 = ev32_direct(x, u)[1]; qhist[n] = q32[2]
        else:
            df, dq, dI, fb = anc.delta(x, u); nfb += fb
            qhist[n] = qhist[n - 1] + dq[2]
            anc.accept(x, u, df, dI)
            maxdrift = max(maxdrift, np.max(np.abs(anc.f - ev64(x, u)[0])))
            if K and n % K == 0: anc.reanchor(x, u)
    return traj, qhist, nit, nfail, nfb, maxdrift

def dd3(qh): return qh[3:] - 3 * qh[2:-1] + 3 * qh[1:-2] - qh[:-3]

for h, nsteps in ((1e-7, 2000), (1e-8, 2000), (1e-9, 2000)):
    ref, qref, nit_ref, _, _, _ = run(h, nsteps, 'f64', tight=True)
    r64, q64, nit64, nf64, _, _ = run(h, nsteps, 'f64')
    print(f'\nh = {h:.0e} s, {nsteps} BE steps (tone 10 kHz, A=0.2); reference = f64 tight Newton ({nit_ref} its)')
    print(f'  f64, SPICE tolerances      : Newton its {nit64}, fails {nf64}, max|vo err| {np.max(np.abs(r64[:,2]-ref[:,2])):.2e} V, max|vd err| {np.max(np.abs(r64[:,0]-ref[:,0])):.2e} V')
    d3ref = dd3(qref); big = np.abs(d3ref) > 0.05 * np.max(np.abs(d3ref))
    for mode, K, b64, lab in (('direct', 0, False, 'f32 direct (all f32)            '), ('delta', 0, False, 'f32 delta all-f32, no re-anchor '), ('delta', 64, False, 'f32 delta all-f32, anchor /64   '),
                              ('delta', 0, True, 'f32 delta + f64 branch dv, no re'), ('delta', 64, True, 'f32 delta + f64 branch dv, /64  '), ('delta', 1024, True, 'f32 delta + f64 branch dv, /1024')):
        tr, qh, nit, nf, nfb, drift = run(h, nsteps, mode, K, b64)
        e3 = np.median(np.abs(dd3(qh)[big] - d3ref[big]) / np.abs(d3ref[big]))
        print(f'  {lab}: Newton its {nit}, fails {nf}, max|vo err| {np.max(np.abs(tr[:,2]-ref[:,2])):.2e} V, max|vd err| {np.max(np.abs(tr[:,0]-ref[:,0])):.2e} V, '
              f'median rel.err of 3rd charge difference (LTE est.) {e3:.1e}' + (f', anchor-residual drift {drift:.1e} A, region fallbacks {nfb}' if mode == 'delta' else ''))
    e3_64 = np.median(np.abs(dd3(q64)[big] - d3ref[big]) / np.abs(d3ref[big]))
    print(f'  (f64 SPICE-tol run: median rel.err of 3rd charge difference {e3_64:.1e})')
