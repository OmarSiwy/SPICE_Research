"""X5: mixed-signal step machine, counted at MATCHED accuracy on the shared example driven by a 52-edge pulse train.
 (1) incumbent: trapezoidal with LTE control, landing on every breakpoint, then a backward-Euler restart at h/10
 (2) TR-BDF2 (gamma = 2 - sqrt 2), embedded error estimate, landing on breakpoints, no restart and no cut
 (2b) hybrid: one TR-BDF2 step as the starter after each breakpoint (no cut), trapezoidal everywhere else
Both use the same z = dq/dt based error estimate and the same tolerance weights, and Newton is converged tightly in both,
so the work-precision curves are comparable. Error is measured at the breakpoints against a tight reference.
 (3) the KCL defect of TR-BDF2's quadratic dense output at two interior points per step, as a testable acceptance contract
 (4) a state event (vo crossing a level) located on the dense output, against the tight reference's crossing times
Run: python3 -I x5_step_machine.py            (period 200 us: the LC ringing never settles between edges)
     python3 -I x5_step_machine.py 2e-3 1e-2,1e-3,1e-4   (period 2 ms: the circuit settles, steps are edge-dominated)
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from shared import P0, evaluate, dc_newton

T, TR_, NPER = (float(sys.argv[1]) if len(sys.argv) > 1 else 200e-6), 1e-6, 26
TOLS = tuple(float(v) for v in sys.argv[2].split(',')) if len(sys.argv) > 2 else (1e-2, 3e-3, 1e-3, 3e-4, 1e-4)
ULO, UHI = 0.9, 1.1
def u_of(t):
    ph = t % T
    if ph < T / 2: return ULO if ph >= TR_ else UHI + (ULO - UHI) * ph / TR_ if t >= T else ULO      # falling edge at k*T (k>=1)
    ph -= T / 2; return UHI if ph >= TR_ else ULO + (UHI - ULO) * ph / TR_                            # rising edge at k*T + T/2
bps = sorted(set([k * T + T / 2 for k in range(NPER)] + [k * T + T / 2 + TR_ for k in range(NPER)] +
                 [k * T for k in range(1, NPER + 1)] + [k * T + TR_ for k in range(1, NPER)]))
TEND = NPER * T; bps = [b for b in bps if b <= TEND + 1e-18]
GAM = 2 - np.sqrt(2); KG = (-3 * GAM ** 2 + 4 * GAM - 2) / (12 * (2 - GAM))
def ev(x, t):
    f, q, G, C, _ = evaluate(x[None, :], u_of(t), P0); return f[0], q[0], G[0], C[0]
NIT = [0]
def solve(a, const, xg, t):
    """solve a*q(x) + f(x,t) + const = 0"""
    x = xg.copy()
    for it in range(60):
        f, q, G, C = ev(x, t); NIT[0] += 1
        dx = np.linalg.solve(a * C + G, -(a * q + f + const))
        dvbe = dx[0] - dx[1]; s = min(1.0, 0.1 / max(abs(dvbe), 1e-30)); x = x + s * dx
        if np.max(np.abs(dx) / (1e-10 * np.abs(x) + 1e-13)) < 1.0: return x
    raise RuntimeError('newton')
def weights(x, reltol): return np.array([np.inf, np.inf, reltol * abs(x[2]) + 1e-6, reltol * abs(x[3]) + 1e-9])   # only the two dynamic unknowns carry LTE

def run(method, reltol, dense=None):
    x = dc_newton(ULO, P0)[0][0]; t = 0.0; h = 1e-7; ib = 0; NIT[0] = 0
    f, q, G, C = ev(x, t); z = -f; zprev = None; hprev = None; restart = True; steps = rej = 0
    out_bp = {}
    while t < TEND - 1e-15:
        while ib < len(bps) and bps[ib] <= t + 1e-15: ib += 1
        tb = bps[ib] if ib < len(bps) else TEND
        hit = False
        if t + h >= tb - 1e-15 * max(1, tb / h): h = tb - t; hit = True
        elif t + 2 * h > tb: h = (tb - t) / 2
        tn = tb if hit else t + h
        use_tb = method == 'trbdf2' or (method == 'hybrid' and restart)
        if not use_tb:
            if restart:                                   # order 1 after a breakpoint: backward Euler, accepted untested
                xn = solve(1 / h, -q / h, x, tn); r = 0.0
            else:
                xn = solve(2 / h, -(2 / h) * q + f, x, tn)
            fn, qn, Gn, Cn = ev(xn, tn); zn = -fn
            if not restart:
                zpp = 2 * ((zn - z) / h - (z - zprev) / hprev) / (h + hprev); eq = h ** 3 / 12 * zpp
                r = np.max(np.abs(eq / np.array([1, 1, Cn[2, 2], Cn[3, 3]])) / weights(xn, reltol))
        else:
            tg = t + GAM * h; a = 2 / (GAM * h)
            xg = solve(a, -a * q + f, x, tg); fg, qg, Gg, Cg = ev(xg, tg); zg = -fg
            a2 = (2 - GAM) / ((1 - GAM) * h)
            xn = solve(a2, -qg / (GAM * (1 - GAM) * h) + (1 - GAM) / (GAM * h) * q, xg, tn)
            fn, qn, Gn, Cn = ev(xn, tn); zn = -fn
            eq = KG * h * (z / GAM - zg / (GAM * (1 - GAM)) + zn / (1 - GAM))
            r = np.max(np.abs(eq / np.array([1, 1, Cn[2, 2], Cn[3, 3]])) / weights(xn, reltol))
        if r > 1.0 and h > 1e-12:
            rej += 1; h *= max(0.2, 0.9 * r ** (-1 / 3)); continue
        if dense is not None and method == 'trbdf2': dense(t, tg, tn, x, xg, xn)
        steps += 1
        if use_tb and method == 'hybrid': zprev, hprev = zg, (1 - GAM) * h      # the starter's stage point is the history of the next trapezoid step
        else: zprev, hprev = z, h
        x, t, f, q, z = xn, tn, fn, qn, zn
        was_restart = restart
        if hit:
            out_bp[round(t * 1e9)] = x.copy()
            if method == 'trap': restart = True; h = max(0.1 * h if h < 1e-6 else 1e-7, 1e-10)    # order 1 and a cut to a tenth (at most a tenth of the edge)
            elif method == 'hybrid': restart = True                                               # next step is one TR-BDF2 starter; no cut
        else:
            if method == 'trap' and was_restart: restart = False
            else:
                restart = False
                h *= min(2.0, max(0.2, 0.9 * max(r, 1e-10) ** (-1 / 3)))
    return steps, rej, NIT[0], out_bp

print(f'pulse period {T*1e6:.0f} us, {2*NPER} edges, t_end {TEND*1e3:.1f} ms')
print(f'stage matrix scalings a (must be equal for gamma = 2 - sqrt 2): TR stage 2/(gamma h) = {2/GAM:.6f}/h, BDF2 stage (2-gamma)/((1-gamma) h) = {(2-GAM)/(1-GAM):.6f}/h')
t0 = time.time()
# dense-output instrumentation for TR-BDF2
xlo = dc_newton(ULO, P0)[0][0]; xhi = dc_newton(UHI, P0)[0][0]; LEVEL = 0.5 * (xlo[2] + xhi[2])
class Dense:
    def __init__(s): s.defect = np.zeros(4); s.events = []
    def __call__(s, t0_, tg, t1, x0, xg, x1):
        # quadratic through the three solution points of the step (Newton form)
        d01 = (xg - x0) / (tg - t0_); d12 = (x1 - xg) / (t1 - tg); d012 = (d12 - d01) / (t1 - t0_)
        P = lambda t: x0 + d01 * (t - t0_) + d012 * (t - t0_) * (t - tg)
        dP = lambda t: d01 + d012 * ((t - t0_) + (t - tg))
        for th in (0.25, 0.75):
            tt = t0_ + th * (t1 - t0_); xx = P(tt); f, q, G, C = ev(xx, tt); NIT[0] -= 0
            s.defect = np.maximum(s.defect, np.abs(C @ dP(tt) + f))
        g0, g1 = x0[2] - LEVEL, x1[2] - LEVEL
        if g0 * g1 < 0:                                   # state event: root of the quadratic in [t0, t1]
            a_, b_, c_ = d012[2], d01[2] - d012[2] * ((t0_) + (tg)) + 0, None
            # solve numerically by bisection on the interpolant (cheap, no solver call)
            lo, hi = t0_, t1
            for _ in range(60):
                mid = 0.5 * (lo + hi)
                if (P(mid)[2] - LEVEL) * g0 > 0: lo = mid
                else: hi = mid
            s.events.append((0.5 * (lo + hi), t1 - t0_))
REFTOL = float(sys.argv[3]) if len(sys.argv) > 3 else 1e-7
ref = Dense(); sR, rR, nR, bpR = run('trbdf2', REFTOL, ref)
print(f'reference: TR-BDF2 at reltol {REFTOL:.0e}: {sR} steps, {nR} Newton iterations, {len(ref.events)} level crossings of vo  [{time.time()-t0:.1f} s]')
keys = sorted(bpR)
def err(bp): return max(abs(bp[k][2] - bpR[k][2]) for k in keys if k in bp)
print(f'\n{"method":10s} {"reltol":>8s} {"steps":>7s} {"rejected":>9s} {"Newton its":>11s} {"max err vo at breakpoints (V)":>30s}')
res = {}
for method in ('trap', 'trbdf2', 'hybrid'):
    for rt in TOLS:
        d = Dense() if method == 'trbdf2' else None
        s, rj, ni, bp = run(method, rt, d); e = err(bp); res[(method, rt)] = (s, ni, e, d)
        print(f'{method:10s} {rt:8.0e} {s:7d} {rj:9d} {ni:11d} {e:30.3e}')
print(f'[{time.time()-t0:.1f} s]')
# matched accuracy: interpolate each work-precision curve in log-log at common error levels
def curve(method):
    pts = sorted((res[(method, rt)][2], res[(method, rt)][0], res[(method, rt)][1]) for rt in TOLS); return np.array(pts)
ct, cb, ch = curve('trap'), curve('trbdf2'), curve('hybrid')
lo = max(ct[0, 0], cb[0, 0], ch[0, 0]); hi = min(ct[-1, 0], cb[-1, 0], ch[-1, 0])
print('\nmatched accuracy (log-log interpolation of the two curves):')
for e in np.geomspace(lo, hi, 4):
    st = np.exp(np.interp(np.log(e), np.log(ct[:, 0]), np.log(ct[:, 1]))); sb = np.exp(np.interp(np.log(e), np.log(cb[:, 0]), np.log(cb[:, 1])))
    nt = np.exp(np.interp(np.log(e), np.log(ct[:, 0]), np.log(ct[:, 2]))); nb = np.exp(np.interp(np.log(e), np.log(cb[:, 0]), np.log(cb[:, 2])))
    sh = np.exp(np.interp(np.log(e), np.log(ch[:, 0]), np.log(ch[:, 1]))); nh = np.exp(np.interp(np.log(e), np.log(ch[:, 0]), np.log(ch[:, 2])))
    print(f'  at max error {e:.1e} V: trapezoid {st:6.0f} steps / {nt:6.0f} its | TR-BDF2 {sb:6.0f} / {nb:6.0f} (steps {st/sb:.2f}x, its {nt/nb:.2f}x) | TR-BDF2 starter + trapezoid {sh:6.0f} / {nh:6.0f} (steps {st/sh:.2f}x, its {nt/nh:.2f}x)')
print('\nTR-BDF2 dense output: KCL defect of the quadratic interpolant (max over the run, two interior points per step) and event location')
print(f'{"reltol":>8s} {"defect rows 0..2 (A)":>34s} {"defect row 3 (V)":>17s} {"err vo (V)":>11s} {"err/(RL x defect row2)":>23s} {"events":>7s} {"max |t*-t*_ref| (s)":>20s} {"as a fraction of h":>19s}')
tref = np.array([e[0] for e in ref.events])
for rt in TOLS:
    s, ni, e, d = res[('trbdf2', rt)]
    te = np.array([x[0] for x in d.events]); hh = np.array([x[1] for x in d.events])
    if len(te) == len(tref): dt = np.abs(te - tref); ev_s = f'{dt.max():20.2e} {np.max(dt / hh):19.3f}'
    else: ev_s = f'{"count differs (" + str(len(te)) + ")":>40s}'
    print(f'{rt:8.0e} {d.defect[0]:11.2e} {d.defect[1]:10.2e} {d.defect[2]:10.2e} {d.defect[3]:17.2e} {e:11.2e} {e / (P0["RL"] * d.defect[2]):23.2f} {len(te):7d} {ev_s}')
