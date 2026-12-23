"""F1b: (1) DAE index of MNA vs MONA on the shared example and its CV-loop variant, measured numerically as the
high-frequency growth of the linearised resolvent (index nu <=> the fastest-growing entry of (jwE + A)^-1 ~ w^(nu-1));
(2) the standard step with trapezoid and backward Euler in both forms: source current / source charge, and node voltages;
(3) Newton iteration counts when a formulation only ADDS unknowns (tableau-like) vs when it changes a junction's causality
(current-controlled branch law, a hybrid/tableau choice).  Run: python3 -I f1b_mona.py
"""
import numpy as np
np.seterr(all='ignore')
VT, VDD = 25.852e-3, 5.0
P = dict(RD=4e3, RE=1e3, RL=1e3, Rs=10.0, L=1e-3, C0=100e-9, a=0.1, k=2e-3, vth=0.5, lam=0.05, IS=1e-14, bf=100.0, br=2.0, Cgs=10e-12)

def mosI(vg, vd):
    vov = vg - P['vth']; k, lam = P['k'], P['lam']
    if np.real(vov) <= 0: return 0.0 * vd
    if np.real(vd) >= np.real(vov): return 0.5 * k * vov * vov * (1 + lam * vd)
    return k * (vov * vd - 0.5 * vd * vd) * (1 + lam * vd)

def bjt(vd, ve, vc):
    IF = P['IS'] * (np.exp((vd - ve) / VT) - 1); IR = P['IS'] * (np.exp((vd - vc) / VT) - 1)
    IB = IF / P['bf'] + IR / P['br']; IE = IF * (1 + 1 / P['bf']) - IR
    return IB, IE, IE - IB

qC = lambda v: P['C0'] * (v + 0.5 * P['a'] * v * v)
vC = lambda q: (-1 + np.sqrt(1 + 2 * P['a'] * q / P['C0'])) / P['a']

def jac(fun, x, *a):
    n = x.size; f0 = fun(x.astype(complex), *a); J = np.zeros((f0.size, n))
    for j in range(n):
        xp = x.astype(complex); h = 1e-30 * max(1.0, abs(x[j])); xp[j] += 1j * h; J[:, j] = fun(xp, *a).imag / h
    return J

# ---------------- MNA, full: x = [vg, vvdd, vd, ve, vo, iL, iVin, iVDD];  F = d/dt q(x) + f(x,u)
def mna_f(x, u, cv):
    vg, vv, vd, ve, vo, iL, iVin, iVDD = x; IB, IE, IC = bjt(vd, ve, vv)
    return np.array([iVin, (vv - vd) / P['RD'] + IC + iVDD, (vd - vv) / P['RD'] + mosI(vg, vd) + IB, ve / P['RE'] - IE + iL,
                     -iL + vo / P['RL'], -(ve - vo) + P['Rs'] * iL, vg - u, vv - VDD])
def mna_q(x, cv):
    vg, vv, vd, ve, vo, iL, iVin, iVDD = x
    return np.array([(P['Cgs'] if cv else 0.0) * vg, 0 * vg, 0 * vg, 0 * vg, qC(vo), P['L'] * iL, 0 * vg, 0 * vg])

# ---------------- MONA: y = [psi_g, psi_vdd, psi_d, psi_e, psi_m, psi_out, qC, qVin, qVDD, (qCgs)];  F(z = y', y, u) = 0
def mona_F(z, y, u, cv):
    eg, ev, ed, ee, em, eo = z[:6]; dqC, dqVin, dqVDD = z[6:9]; dqCgs = z[9] if cv else 0.0
    IB, IE, IC = bjt(ed, ee, ev); iL = (y[3] - y[4]) / P['L']
    F = [dqCgs + dqVin, (ev - ed) / P['RD'] + IC + dqVDD, (ed - ev) / P['RD'] + mosI(eg, ed) + IB, ee / P['RE'] - IE + iL,
         -iL + (em - eo) / P['Rs'], -(em - eo) / P['Rs'] + eo / P['RL'] + dqC, eo - vC(y[6]), eg - u, ev - VDD]
    if cv: F.append(eg - y[9] / P['Cgs'])
    return np.array(F)

def newton(fun, x0, tol=1e-13, maxit=60):
    x = x0.copy()
    for it in range(maxit):
        f = fun(x.astype(complex)).real; J = jac(fun, x); dx = np.linalg.solve(J, -f); x = x + dx
        if np.max(np.abs(dx) / (np.abs(x) + 1e-9)) < tol: break
    return x, it + 1

# ---------------- operating point
x0 = np.array([1.0, 5.0, 3.6, 2.9, 2.86, 2.86e-3, 0.0, -6e-3])
xop, _ = newton(lambda x: mna_f(x, 1.0, False), x0)
print('OP (MNA full): vd ve vo iL =', np.round(xop[2:6], 6), ' reference 3.592397 2.892613 2.863973 2.863973e-3')

print('\n(1) index from the resolvent growth, linearised at the operating point')
def slopes(E, A, b, names):
    """entry-wise growth exponents of the resolvent between w1 and w2 (scale-free, unlike a matrix norm in mixed units)."""
    w1, w2 = 1e11, 1e13
    R1 = np.linalg.inv(1j * w1 * E + A); R2 = np.linalg.inv(1j * w2 * E + A)
    big = np.abs(R2) > 1e-12 * np.abs(R2).max()
    sl = np.where(big, np.log10(np.abs(R2) / np.maximum(np.abs(R1), 1e-300)) / 2, -9.0)
    y1, y2 = R1 @ b, R2 @ b
    s = np.array([np.log10(abs(y2[i]) / abs(y1[i])) / 2 if abs(y1[i]) > 0 else -np.inf for i in range(len(b))])
    return float(sl.max()), s
for cv in (False, True):
    A = jac(lambda x: mna_f(x, 1.0, cv), xop); E = jac(lambda x: mna_q(x, cv), xop); b = np.zeros(8); b[6] = 1.0
    sn, s = slopes(E, A, b, None)
    print(f'  MNA  {"CV-loop" if cv else "base   "}: unknowns 8 (4 after eliminating sources), rank E = {np.linalg.matrix_rank(E)}, '
          f'largest entry-wise resolvent slope {sn:+.2f} -> index {int(round(sn)) + 1}; input->unknown slopes max {s.max():+.2f} (iVin: {s[6]:+.2f})')
    ny = 10 if cv else 9
    y = np.zeros(ny); y[3] = P['L'] * xop[5]; y[6] = qC(xop[4])
    if cv: y[9] = P['Cgs'] * 1.0
    z = np.zeros(ny); z[:6] = [1.0, 5.0, xop[2], xop[3], xop[3], xop[4]]; z[8] = xop[7]
    r = mona_F(z, y, 1.0, cv); assert np.max(np.abs(r)) < 1e-9, r
    Em = jac(lambda zz: mona_F(zz, y.astype(complex), 1.0, cv), z); Am = jac(lambda yy: mona_F(z.astype(complex), yy, 1.0, cv), y)
    bm = np.zeros(ny); bm[7] = 1.0
    sn, s = slopes(Em, Am, bm, None)
    print(f'  MONA {"CV-loop" if cv else "base   "}: unknowns {ny}, rank E = {np.linalg.matrix_rank(Em)}, cond(E) = {np.linalg.cond(Em):.1e}, '
          f'largest entry-wise resolvent slope {sn:+.2f} -> index {int(round(sn)) + 1}; input->unknown slopes max {s.max():+.2f} (qVin: {s[7]:+.2f})')

print('\n(2) standard step (u: 1.0 -> 1.1 V over 2 us, h = 2 us), CV-loop variant')
u_of = lambda t: 1.0 + 0.1 * min(t / 2e-6, 1.0); h = 2e-6; nst = 6
for meth in ('BE', 'TR'):
    # MNA
    x = xop.copy(); q = mna_q(x, True).real; dq = np.zeros(8); iv = []; vo_m = []
    for n in range(1, nst + 1):
        u = u_of(n * h)
        if meth == 'BE': fun = lambda xx: (mna_q(xx, True) - q) / h + mna_f(xx, u, True)
        else: fun = lambda xx: 2 * (mna_q(xx, True) - q) / h - dq + mna_f(xx, u, True)
        xn, _ = newton(fun, x); qn = mna_q(xn, True).real
        dq = (qn - q) / h if meth == 'BE' else 2 * (qn - q) / h - dq
        x, q = xn, qn; iv.append(x[6]); vo_m.append(x[4])
    # MONA (unknown: z = y' at the new point)
    y = np.zeros(10); y[3] = P['L'] * xop[5]; y[6] = qC(xop[4]); y[9] = P['Cgs'] * 1.0
    z = np.zeros(10); z[:6] = [1.0, 5.0, xop[2], xop[3], xop[3], xop[4]]; z[8] = xop[7]
    qv = []; dqv = []; vo_o = []
    for n in range(1, nst + 1):
        u = u_of(n * h)
        if meth == 'BE': fun = lambda zz: mona_F(zz, y + h * zz, u, True)
        else: fun = lambda zz: mona_F(zz, y + 0.5 * h * (z + zz), u, True)
        zn, _ = newton(fun, z)
        y = y + h * zn if meth == 'BE' else y + 0.5 * h * (z + zn); z = zn
        qv.append(y[7]); dqv.append(z[7]); vo_o.append(z[5])
    print(f'  {meth}: MNA  iVin [uA]          = {np.round(np.array(iv) * 1e6, 4)}')
    print(f'      MONA qVin [pC]          = {np.round(np.array(qv) * 1e12, 4)}')
    print(f'      MONA d/dt qVin [uA]     = {np.round(np.array(dqv) * 1e6, 4)}   (the current, if asked for, from the same rule)')
    print(f'      max |v_out(MNA) - v_out(MONA)| = {np.max(np.abs(np.array(vo_m) - np.array(vo_o))):.1e} V')

print('\n(3) Newton iterations, DC, plain Newton (no limiting, no damping), stop at max|dx| < 1e-9')
def f4(x, u):
    vd, ve, vo, iL = x; IB, IE, IC = bjt(vd, ve, VDD)
    return np.array([(vd - VDD) / P['RD'] + mosI(u, vd) + IB, ve / P['RE'] - IE + iL, -iL + vo / P['RL'], -(ve - vo) + P['Rs'] * iL])
def f5(x, u, causality):
    """extra unknown iF = forward junction current. 'v': iF - IS(exp(vbe/VT) - 1) = 0 ; 'i': vbe - VT ln(1 + iF/IS) = 0"""
    vd, ve, vo, iL, iF = x; IR = P['IS'] * (np.exp((vd - VDD) / VT) - 1)
    IB = iF / P['bf'] + IR / P['br']; IE = iF * (1 + 1 / P['bf']) - IR
    last = iF - P['IS'] * (np.exp((vd - ve) / VT) - 1) if causality == 'v' else (vd - ve) - VT * np.log(1 + iF / P['IS'])
    return np.array([(vd - VDD) / P['RD'] + mosI(u, vd) + IB, ve / P['RE'] - IE + iL, -iL + vo / P['RL'], -(ve - vo) + P['Rs'] * iL, last])
def count(fun, x0, guard=False, maxit=400):
    x = x0.copy(); tr = []
    for it in range(maxit):
        f = fun(x.astype(complex)).real; J = jac(fun, x)
        if not np.all(np.isfinite(J)) or not np.all(np.isfinite(f)): return None, it + 1, tr
        dx = np.linalg.solve(J, -f)
        if guard:                                       # keep 1 + iF/IS > 0 : a domain guard, not a voltage limiter
            while x[4] + dx[4] <= -P['IS'] * (1 - 1e-6): dx = dx * 0.5
        x = x + dx; tr.append(x.copy())
        if np.max(np.abs(dx)) < 1e-9: return x, it + 1, tr
    return x, maxit, tr
cases = [('from zero, u = 1.0', np.zeros(4), 1.0), ('from the OP at u = 1.0 to u = 1.1', xop[2:6].copy(), 1.1),
         ('from the OP at u = 1.0 to u = 2.0 (M1 hard on)', xop[2:6].copy(), 2.0), ('from the OP at u = 1.0 to u = 0.4 (M1 off)', xop[2:6].copy(), 0.4)]
for name, s4, u in cases:
    xa, na, ta = count(lambda x: f4(x, u), s4)
    iF0 = P['IS'] * (np.exp((s4[0] - s4[1]) / VT) - 1)
    xb, nb, tb = count(lambda x: f5(x, u, 'v'), np.append(s4, iF0))
    xc, nc, tc = count(lambda x: f5(x, u, 'i'), np.append(s4, iF0), guard=True)
    same = max(np.max(np.abs(a - b[:4])) for a, b in zip(ta, tb)) if nb == na else float('nan')
    ok = lambda x, ref: 'ok' if x is not None and ref is not None and np.max(np.abs(x[:4] - ref[:4])) < 1e-6 else 'FAILED'
    print(f'  {name:48s}: MNA {na:3d} | + iF unknown, same causality {nb:3d} (max iterate difference {same:.1e}) | '
          f'iF unknown, v = VT ln(1 + iF/IS) {nc:3d} [{ok(xc, xa)}]')
