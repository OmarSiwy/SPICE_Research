#!/usr/bin/env python3
"""y5_imex.py -- lead 5: implicit-explicit / linearly implicit steps with a factor that never changes.  Run: python3 -I y5_imex.py
Circuit: 8 CMOS inverters (round-3 bench: charge-storing EKV-style MOSFETs), each driving a 6-segment RC wire with
segment values drawn log-uniformly (5 to 316 ohm, 0.02 to 1 fF): 56 unknowns, 16 MOSFETs, two input edges, 0.8 ns.
Charge form d/dt Q(x) + F(x, t) = 0.  Fixed step h for every method except the adaptive incumbent.
  TR-N      trapezoid, full Newton (fresh Jacobian and factor every iteration), SPICE tolerances
  TRBDF2-N  TR-BDF2, full Newton per stage
  chord     BDF2, chord iterations to the same tolerance with ONE factor of J0 = 3/(2h) Cbar + Gbar, never refreshed
  IMEX-k    BDF2, extrapolated start, exactly k passes with that factor, no convergence test (k = 1 is the semi-implicit BDF2)
J0 variants: 'lin' = wires only in Gbar (devices fully explicit) | 'op' = Jacobian at the t = 0 operating point |
             'avg' = mean of the Jacobians at the two logic states.  Cbar always holds the device capacitance of that variant.
Reference: TR-BDF2 Newton at h = 0.15625 ps.  Error: max over the 8 wire ends and all 5 ps sample times.
"""
import sys, os, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import numpy as np
import bench as B

t00 = time.process_time(); GAM = 2 - np.sqrt(2.0); TSTOP = 0.8e-9; REC = 5e-12


def rc_chain(n=8, m=6, seed=0):
    r = np.random.default_rng(seed); c = B.Ckt(); i = c.known(*B.pulse(50e-12, 20e-12, 300e-12, 2)); probe = []
    for s in range(n):
        o = c.node(); c.inv(i, o, cl=0.3e-15); prev = o
        for k in range(m):
            nx = c.node(); c.res(prev, nx, 1 / 10 ** r.uniform(0.7, 2.5)); c.cap(nx, c.gnd, 10 ** r.uniform(-16.7, -15.0)); prev = nx
        probe.append(prev); i = prev
    c = c.finalize(); c.probe = np.array(probe); return c


def tol_ok(dx, x): return np.all(np.abs(dx) <= 1e-3 * np.abs(x) + 1e-6)


def run(c, x0, h, method, J0=None, k=1, keep=False):
    nst = int(round(TSTOP / h)); every = int(round(REC / h)) if not keep else 1
    cnt = dict(steps=nst, LU=0, Ef=0, Ev=0, S=0, fail=0, its=0); x = x0.copy(); xm = x0.copy()
    F, Q, _, _ = c.ev(x, c.vk(0.0), False); iq = -F; Qm = Q.copy(); out = [x[c.probe].copy()]; full = [x.copy()]; lu0 = None

    def newton(res, xg):
        xx = xg.copy()
        for it in range(40):
            R, Jd = res(xx); cnt['Ef'] += 1; lu = c.lu(Jd); cnt['LU'] += 1; dx = -lu.solve(R); cnt['S'] += 1; xx = xx + dx; cnt['its'] += 1
            if tol_ok(dx, xx): return xx
        cnt['fail'] += 1; return xx
    if method in ('chord', 'imex'):
        lu0 = c.lu(1.5 / h * J0[1] + J0[0]); cnt['LU'] += 1
    for s in range(1, nst + 1):
        t1 = s * h
        if method == 'TR':
            a = 2 / h; vk = c.vk(t1)
            def res(xx):
                F, Q_, Gd, Cd = c.ev(xx, vk, True); return a * (Q_ - Q) - iq + F, a * Cd + Gd
            xn = newton(res, x); F, Qn, _, _ = c.ev(xn, vk, False); cnt['Ev'] += 1; iq = a * (Qn - Q) - iq
        elif method == 'TRBDF2':
            a = 2 / (GAM * h); vk = c.vk(t1 - h + GAM * h)
            def res(xx):
                F, Q_, Gd, Cd = c.ev(xx, vk, True); return a * (Q_ - Q) - iq + F, a * Cd + Gd
            xg = newton(res, x); _, Qg, _, _ = c.ev(xg, vk, False); cnt['Ev'] += 1
            a1 = 1 / (GAM * (2 - GAM)); a0 = (1 - GAM) ** 2 / (GAM * (2 - GAM)); be = (1 - GAM) / (2 - GAM); vk = c.vk(t1)
            def res2(xx):
                F, Q_, Gd, Cd = c.ev(xx, vk, True); return (Q_ - a1 * Qg + a0 * Q) / (be * h) + F, Cd / (be * h) + Gd
            xn = newton(res2, xg); F, Qn, _, _ = c.ev(xn, vk, False); cnt['Ev'] += 1; iq = -F
        else:
            vk = c.vk(t1); xn = 2 * x - xm; npass = k if method == 'imex' else 40; conv = False
            for it in range(npass):
                F, Q_, _, _ = c.ev(xn, vk, False); cnt['Ev'] += 1; dx = -lu0.solve((3 * Q_ - 4 * Q + Qm) / (2 * h) + F); cnt['S'] += 1; xn = xn + dx; cnt['its'] += 1
                if method == 'chord' and tol_ok(dx, xn): conv = True; break
            if method == 'chord' and not conv: cnt['fail'] += 1
            _, Qn, _, _ = c.ev(xn, vk, False); cnt['Ev'] += 1; Qm = Q
        if not np.all(np.isfinite(xn)) or np.abs(xn).max() > 10: return None, cnt, None
        xm = x; x = xn; Q = Qn
        if s % every == 0: out.append(x[c.probe].copy())
        if keep and s % 320 == 0: full.append(x.copy())
    return np.array(out), cnt, full


c = rc_chain(); N = c.N; x0 = B.robust_op(c); x1 = B.robust_op(c, t=100e-12)
_, _, Gd0, Cd0 = c.ev(x0, c.vk(0.0), True); _, _, Gd1, Cd1 = c.ev(x1, c.vk(100e-12), True)
gl = c.GlD.copy(); gl[c.pD] += 1e-12
JV = dict(lin=(gl, 0.5 * (Cd0 + Cd1)), op=(Gd0, Cd0), avg=(0.5 * (Gd0 + Gd1), 0.5 * (Cd0 + Cd1)))
ew = np.linalg.eigvals(np.linalg.solve(c.mat(0.5 * (Cd0 + Cd1)).toarray(), c.mat(gl).toarray()))
print(f'circuit: {N} unknowns, {c.M} MOSFETs; wire-only stiffness: eigenvalues of C^-1 G_wire from {np.abs(ew).min():.2e} to {np.abs(ew).max():.2e} 1/s (an explicit method would need h < {2/np.abs(ew).max()*1e15:.1f} fs)')
href = 0.15625e-12; ref, cr, fulls = run(c, x0, href, 'TRBDF2', keep=True); tref = np.arange(ref.shape[0]) * href
grid = ref[::int(round(REC / href))]
print(f'reference: TR-BDF2 Newton, h = {href*1e12:.5f} ps, {cr["steps"]} steps, {cr["LU"]} factorisations   [cpu {time.process_time()-t00:.1f} s]')
# contraction factor of the frozen factor along the reference trajectory (states every 50 ps)
print('spectral radius of I - J0^-1 J(t) along the reference trajectory (max over 17 states); chord and IMEX need it well below 1')
states = [(fulls[i], i * 320 * href) for i in range(len(fulls))]
for h in (5e-12, 2.5e-12, 1.25e-12, 0.625e-12, 0.3125e-12):
    row = []
    for nm, (Gb, Cb) in JV.items():
        J0d = c.mat(1.5 / h * Cb + Gb).toarray(); rho = 0.0
        for xs, ts in states:
            _, _, Gd, Cd = c.ev(xs, c.vk(ts), True); Jd = c.mat(1.5 / h * Cd + Gd).toarray()
            rho = max(rho, np.abs(np.linalg.eigvals(np.eye(N) - np.linalg.solve(J0d, Jd))).max())
        row.append(f'{nm} {rho:6.2f}')
    print(f'   h = {h*1e12:6.4f} ps: ' + ' | '.join(row))

rows = []
def report(lab, h, o, cnt):
    if o is None: print(f'   {lab:22s} h={h*1e12:7.4f} ps  UNSTABLE (blew up)'); return
    err = np.abs(o - grid).max(); rows.append((lab, h, err, dict(cnt)))
    print(f'   {lab:22s} h={h*1e12:7.4f} ps  steps {cnt["steps"]:5d}  factorisations {cnt["LU"]:5d}  evals with Jacobian {cnt["Ef"]:5d}  value-only evals {cnt["Ev"]:5d}  solves {cnt["S"]:5d}  '
          f'its/step {cnt["its"]/cnt["steps"]:.2f}  not converged {cnt["fail"]:4d}  max error {err*1e3:8.3f} mV')

r = B.tran(c, x0, TSTOP, mode='ng', probe=c.probe); ea = max(np.abs(np.interp(r['t'], tref, ref[:, j]) - r['x'][:, j]).max() for j in range(len(c.probe)))
ca = r['cnt']; print(f'\nadaptive incumbent (bench.tran, trapezoid + Newton, reltol 1e-3): steps {ca["steps"]} (+{ca["rej"]} rejected), factorisations {ca["LU"]}, evals with Jacobian {ca["Ef"]:.0f}, '
                     f'value-only {ca["Ev"]:.0f}, solves {ca["S"]}, max error {ea*1e3:.3f} mV')
print('\nfixed-step runs')
HS = (5e-12, 2.5e-12, 1.25e-12, 0.625e-12, 0.3125e-12)
for h in HS: report('TR-N', h, *run(c, x0, h, 'TR')[:2])
for h in HS: report('TRBDF2-N', h, *run(c, x0, h, 'TRBDF2')[:2])
for nm in ('op', 'avg', 'lin'):
    for h in HS: report(f'chord/{nm}', h, *run(c, x0, h, 'chord', JV[nm])[:2])
for nm in ('avg', 'lin'):
    for k in (1, 2):
        for h in HS: report(f'IMEX-{k}/{nm}', h, *run(c, x0, h, 'imex', JV[nm], k)[:2])

print('\nmatched accuracy: the largest step of each method whose max error is under the target; cost under two price sets (multiply-add pairs)')
PR = dict(housekeeping=dict(F=7.21e9, S=2.07e7, Ef=6.36e8, Ev=2.36e8), RAM128=dict(F=8.75e8, S=9.41e6, Ef=9.27e8, Ev=3.45e8))
for target in (20e-3, 5e-3, 1e-3):
    print(f'  target {target*1e3:.0f} mV')
    base = {}
    for lab in dict.fromkeys(r_[0] for r_ in rows):
        ok = [r_ for r_ in rows if r_[0] == lab and r_[2] <= target and r_[3]['fail'] == 0]
        if not ok: print(f'     {lab:22s} no step in the scan meets it'); continue
        _, h, err, cnt = max(ok, key=lambda q: q[1]); cost = {p: cnt['LU'] * v['F'] + cnt['S'] * v['S'] + cnt['Ef'] * v['Ef'] + cnt['Ev'] * v['Ev'] for p, v in PR.items()}
        if lab == 'TR-N': base = cost
        print(f'     {lab:22s} h={h*1e12:7.4f} ps  steps {cnt["steps"]:5d}  factorisations {cnt["LU"]:5d}  device evals {cnt["Ef"]+cnt["Ev"]:5d}  err {err*1e3:6.3f} mV   '
              + '   '.join(f'{p}: {cost[p]:.2e}' + (f' ({base[p]/cost[p]:.2f}x vs TR-N)' if base else '') for p in PR))
print(f'cpu {time.process_time()-t00:.1f} s')
