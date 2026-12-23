"""E5: (A) DC operating point from zero on the shared example with three junction limiters:
none / SPICE pnjlim / load-line limiter (junction solved exactly against the Thevenin load line of the
linearised rest of the circuit; exact K = P^T J_rest^-1 B, or a diagonal 'local' estimate).
(B) follow-up checks for E4 (rail-torn preconditioner).
Run: python3 -I e5_limiter.py
"""
import sys
sys.path.insert(0, '/home/claude/work/experiments')
import numpy as np
from shared import *

P = P0
IS, bf, br = P['IS'], P['bf'], P['br']
VCRIT = VT * np.log(VT / (np.sqrt(2) * IS))
Bm = np.array([[1 / bf, 1 / br], [-(1 + 1 / bf), 1.0], [0, 0], [0, 0]])       # how IF, IR enter the residual rows
Pm = np.array([[1.0, 1.0], [-1.0, 0.0], [0, 0], [0, 0]])                         # vbe = vd - ve ; vbc = vd - VDD
voff = np.array([0.0, -VDD])
def phi(v): return IS * (np.exp(np.minimum(v, 5.0) / VT) - 1)
def dphi(v): return IS * np.exp(np.minimum(v, 5.0) / VT) / VT

def rest(x, u):
    """residual and Jacobian of everything except the two junction currents"""
    vd, ve, vo, iL = x
    ID, gm, gds = [float(a) for a in mos(u, np.array(vd), P)]
    f = np.array([(vd - VDD) / P['RD'] + ID, ve / P['RE'] + iL, -iL + vo / P['RL'], -(ve - vo) + P['Rs'] * iL])
    J = np.array([[1 / P['RD'] + gds, 0, 0, 0], [0, 1 / P['RE'], 0, 1], [0, 0, 1 / P['RL'], -1], [0, -1, 1, P['Rs']]])
    return f, J

def pnjlim(vnew, vold):
    if vnew > VCRIT and abs(vnew - vold) > 2 * VT:
        if vold > 0:
            arg = 1 + (vnew - vold) / VT
            return vold + VT * np.log(arg) if arg > 0 else VCRIT
        return VT * np.log(vnew / VT)
    return vnew

def scalar_loadline(v0, kappa):
    """solve v + kappa*phi(v) = v0 for kappa > 0 (monotone); safeguarded Newton, log-domain start"""
    v = v0 if v0 < 0 else min(v0, VT * np.log(max(v0, VT) / (kappa * IS) + 1.0))
    for _ in range(30):
        g = v + kappa * phi(v) - v0
        dv = -g / (1 + kappa * dphi(v)); v += dv
        if abs(dv) < 1e-13: break
    return v

def solve_dc(limiter, u=1.0, reltol=1e-3, vntol=1e-6, abstol=1e-12, tight=False, maxit=200):
    x = np.zeros(4); vl = Pm.T @ x + voff          # junction linearisation voltages [vbe, vbc]
    inner = 0
    for it in range(1, maxit + 1):
        fr, Jr = rest(x, u)
        g = dphi(vl); i0 = phi(vl)
        J = Jr + Bm @ np.diag(g) @ Pm.T
        rhs = -(fr - Jr @ x) - Bm @ (i0 - g * (vl - voff))     # SPICE style: solve for x_new directly, junctions linearised at vl
        xN = np.linalg.solve(J, rhs)
        vN = Pm.T @ xN + voff
        if limiter == 'none': vnew = vN.copy()
        elif limiter == 'pnjlim': vnew = np.array([pnjlim(vN[k], vl[k]) for k in range(2)])
        else:
            ilin = i0 + g * (vN - vl)                              # junction currents on the tangent at the proposal
            if limiter == 'loadline-exact':
                K = Pm.T @ np.linalg.solve(Jr, Bm)               # 2x2 Thevenin matrix of the linearised rest
                v0 = vN + K @ ilin; v = np.array([min(vN[k], vl[k] + 0.0) if False else vl[k] for k in range(2)])
                v = np.minimum(vN, np.maximum(vl, VCRIT))        # start
                for _ in range(60):                               # small dense Newton on v + K phi(v) = v0, damped
                    r = v + K @ phi(v) - v0; dv = np.linalg.solve(np.eye(2) + K * dphi(v)[None, :], -r)
                    dv = np.clip(dv, -5 * VT, 5 * VT); v = v + dv; inner += 1
                    if np.max(np.abs(dv)) < 1e-12: break
                vnew = v
            else:                                                 # local: diagonal estimate of each junction's Thevenin resistance
                Dinv = 1 / np.diag(Jr); vnew = vN.copy()
                for k in range(2):
                    kappa = float(Pm[:, k] @ (Dinv * Bm[:, k]))
                    vnew[k] = scalar_loadline(vN[k] + kappa * ilin[k], kappa) if kappa > 0 else pnjlim(vN[k], vl[k])
        dx = xN - x
        tol = (1e-10 * np.abs(xN) + 1e-13) if tight else reltol * np.maximum(np.abs(xN), np.abs(x)) + np.array([vntol] * 3 + [abstol])
        conv = np.all(np.abs(dx) <= tol) and np.all(np.abs(vnew - vN) <= (1e-12 if tight else reltol * np.abs(vN) + vntol))
        x = xN; vl = vnew
        if conv: return it, x, inner
    return None, x, inner

print('(A) DC operating point from x=0 on the shared example, u=1.0 V')
xref = dc_newton(1.0, P)[0][0]
for lim in ('none', 'pnjlim', 'loadline-local', 'loadline-exact'):
    out = []
    for tight in (False, True):
        it, x, inner = solve_dc(lim, tight=tight)
        out.append(f'{"tight" if tight else "SPICE tol"}: {it} its (|x-xref|max {np.max(np.abs(x-xref)):.1e})')
    print(f'  {lim:15s}: ' + ' ; '.join(out))
print('  robustness sweep (iterations at SPICE tol) over u and IS-scaled junctions:')
for u in (0.6, 1.0, 1.5, 2.5):
    row = []
    for lim in ('none', 'pnjlim', 'loadline-local', 'loadline-exact'):
        it, x, _ = solve_dc(lim, u=u); row.append(f'{lim}={it}')
    print(f'    u={u}: ' + ', '.join(row))

# ---------------- (B) E4 follow-ups ----------------
src = open('/home/claude/work/experiments/e4_rails.py').read()
exec(src[:src.index("A, isG = experiment(40, 40, 'base")])
print('\n(B) rail-torn preconditioner follow-ups')
experiment(40, 40, 'base 40x40, coupling caps p=0.3')
experiment(40, 40, 'half the cells switching (f_sw=0.5)', f_sw=0.5)
experiment(40, 40, 'dense coupling caps p=1.0', p_cc=1.0)
A, Plin, isG = build(40, 40, f_sw=1.0); n = A.shape[0]; b = np.random.default_rng(1).standard_normal(n)
x = sla.splu(A.tocsc()).solve(b)
print(f'\n  degenerate case (all 1600 cascaded cells in the high-gain region): DIRECT sparse LU relative residual = {np.linalg.norm(A@x-b)/np.linalg.norm(b):.1e}, |x|max = {np.max(np.abs(x)):.1e}')
