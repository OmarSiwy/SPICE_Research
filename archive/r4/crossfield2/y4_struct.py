#!/usr/bin/env python3
"""y4_struct.py -- lead 4: structural analysis of charge/flux MNA from declared stamp patterns.  Run: python3 -I y4_struct.py
For each circuit (full MNA: node voltages + branch currents of inductors and voltage sources; C x' + G x = b):
  S  Pryce's signature method on the declared patterns (sigma = 1 where a row holds d/dt of an unknown, 0 where it holds the
     unknown only): highest-value transversal, canonical offsets c, d, structural index, degrees of freedom, and the
     method's own success check (system Jacobian non-singular, evaluated with the circuit's numbers).
  T  topological test: CV-loops (contract capacitors, then voltage sources must form a forest) and LI-cutsets
     (delete inductors and current sources, every node must still reach ground).
  N  numerical truth: index = 1 + growth exponent of ||(sC+G)^-1||, degrees of freedom = finite eigenvalues of the pencil.
Circuits: the shared example in full MNA (8 unknowns), its CV-loop variant (C_gs across Vin), an LI-cutset variant (the
inductor split in two with a bare node between), a floating-capacitor variant (index 1), all with unit-scale element values.
Then: what an integrator does with an index-2 unknown (ringing, and the 1/h amplification of the Newton tolerance), and the
cost of both tests on a real extracted design (RAM128, 152,974 unknowns; round-3 cache, read only).
"""
import time, pickle, signal
import numpy as np, scipy.linalg as la, scipy.sparse as sp
from scipy.optimize import linear_sum_assignment
from scipy.sparse.csgraph import connected_components, min_weight_full_bipartite_matching, maximum_bipartite_matching

NEG = -10 ** 6


class Net:
    def __init__(s, names): s.names = ['gnd'] + names; s.idx = {n: i for i, n in enumerate(s.names)}; s.el = []
    def add(s, kind, name, a, b, val=1.0, cp='gnd', cm='gnd'): s.el.append((kind, name, s.idx[a], s.idx[b], val, s.idx[cp], s.idx[cm])); return s
    def build(s):
        nn = len(s.names) - 1; br = [e for e in s.el if e[0] in 'LV']; n = nn + len(br)
        C = np.zeros((n, n)); G = np.zeros((n, n)); PC = np.zeros((n, n), bool); PG = np.zeros((n, n), bool); lab = ['v_' + x for x in s.names[1:]]; k = nn; src = {}
        def st(Mx, P, i, j, v):
            if i > 0 and j > 0: Mx[i - 1, j - 1] += v; P[i - 1, j - 1] = True
        for kind, name, a, b, val, cp, cm in s.el:
            if kind in 'RC':
                Mx, P, g = (G, PG, 1 / val) if kind == 'R' else (C, PC, val)
                st(Mx, P, a, a, g); st(Mx, P, b, b, g); st(Mx, P, a, b, -g); st(Mx, P, b, a, -g)
            elif kind == 'G':
                st(G, PG, a, cp, val); st(G, PG, a, cm, -val); st(G, PG, b, cp, -val); st(G, PG, b, cm, val)
            elif kind in 'LV':
                for nd, sg in ((a, 1.0), (b, -1.0)):
                    if nd > 0: G[nd - 1, k] += sg; PG[nd - 1, k] = True; G[k, nd - 1] += sg; PG[k, nd - 1] = True
                if kind == 'L': C[k, k] -= val; PC[k, k] = True
                else: src[name] = k
                lab.append('i_' + name); k += 1
        return C, G, PC, PG, lab, src


def pryce(PC, PG, C, G):
    n = PC.shape[0]; S = np.where(PC, 1, np.where(PG, 0, NEG)); r, ci = linear_sum_assignment(S, maximize=True)
    if (S[r, ci] == NEG).any(): return None
    c = np.zeros(n, int)
    for _ in range(10 * n):
        d = (S + c[:, None]).max(axis=0); cn = d[ci] - S[r, ci]
        if (cn == c).all(): break
        c = cn
    dc = d[None, :] - c[:, None]; J = np.where((dc == 1) & PC, C, 0.0) + np.where((dc == 0) & PG & ~PC, G, 0.0)
    sv = la.svdvals(J); return dict(c=c, d=d, index=int(c.max() + (1 if (d == 0).any() else 0)), dof=int(d.sum() - c.sum()), ok=bool(sv[-1] > 1e-9 * sv[0]))


def topo(net):
    nn = len(net.names)
    def mk():
        p = list(range(nn))
        def f(i):
            while p[i] != i: p[i] = p[p[i]]; i = p[i]
            return i
        return p, f
    p, f = mk(); cv = []
    for e in net.el:
        if e[0] == 'C': p[f(e[2])] = f(e[3])
    for e in net.el:
        if e[0] == 'V':
            if f(e[2]) == f(e[3]): cv.append('i_' + e[1])
            else: p[f(e[2])] = f(e[3])
    p, f = mk()
    for e in net.el:
        if e[0] in 'RCV': p[f(e[2])] = f(e[3])
    return cv, ['v_' + net.names[i] for i in range(1, nn) if f(i) != f(0)]


def truth(C, G):
    w = la.eigvals(-G, C); dof = int((np.isfinite(w) & (np.abs(w) < 1e7)).sum())
    f = lambda s: np.linalg.norm(np.linalg.inv(s * C + G), 2); k = np.log(f(1e8) / f(1e6)) / np.log(100.0)
    return int(round(k)) + 1, dof, int(np.linalg.matrix_rank(C))


def base():
    n = Net(['in', 'dd', 'd', 'e', 'o'])
    n.add('V', 'Vin', 'in', 'gnd').add('V', 'Vdd', 'dd', 'gnd').add('R', 'RD', 'd', 'dd', 4.0)
    n.add('G', 'M_gm', 'd', 'gnd', 1.5, 'in', 'gnd').add('R', 'M_gds', 'd', 'gnd', 20.0)                  # MOSFET, linearised
    n.add('R', 'Q_gpi', 'd', 'e', 2.0).add('G', 'Q_gm', 'dd', 'e', 5.0, 'd', 'e').add('R', 'Q_gmu', 'd', 'dd', 50.0)   # BJT: base d, emitter e, collector dd
    n.add('R', 'RE', 'e', 'gnd', 1.0).add('R', 'RL', 'o', 'gnd', 1.0).add('C', 'C0', 'o', 'gnd', 1.0)
    return n


def circuits():
    a = base().add('L', 'L', 'e', 'o', 1.0)
    b = base().add('L', 'L', 'e', 'o', 1.0).add('C', 'Cgs', 'in', 'gnd', 0.5)
    c = base(); c.names.append('m'); c.idx['m'] = len(c.names) - 1; c.add('L', 'L1', 'e', 'm', 0.5).add('L', 'L2', 'm', 'o', 0.5)
    d = base().add('L', 'L', 'e', 'o', 1.0).add('C', 'Cc', 'd', 'e', 0.3)
    return (('shared example, full MNA', a), ('CV-loop variant (C_gs across Vin)', b), ('LI-cutset variant (bare node between two inductors)', c), ('floating capacitor d-e (index 1)', d))


print('== structural (S), topological (T) and numerical (N) analysis')
store = {}
for name, net in circuits():
    C, G, PC, PG, lab, src = net.build(); store[name] = (C, G, lab, src); P = pryce(PC, PG, C, G); cv, cut = topo(net); ti, tdof, rk = truth(C, G)
    print(f'  {name}: {len(lab)} unknowns {lab}')
    if P is None: print('     S: structurally singular')
    else:
        need = [lab[j] for j in range(len(lab)) if P['d'][j] >= 1]; hid = [f'row {lab[i]}' for i in range(len(lab)) if P['c'][i] >= 1]
        print(f'     S: structural index {P["index"]}, degrees of freedom {P["dof"]}, success check {"passed" if P["ok"] else "FAILED (system Jacobian singular: the result is not valid)"}; '
              f'unknowns that appear differentiated (d=1): {need}; rows that must be differentiated (c=1): {hid if hid else "none"}')
    print(f'     T: CV-loop source currents {cv if cv else "none"}; nodes cut off by inductors and current sources {cut if cut else "none"} -> index {"2" if cv or cut else "<= 1"}')
    print(f'     N: index {ti}, degrees of freedom {tdof}, rank C {rk} of {len(lab)}; rows with no d/dt entry (algebraic by pattern): {int((~PC.any(axis=1)).sum())}')

# ---------------------------------------------------------------- what the integrator does with the index-2 unknown
C, G, lab, src = store['CV-loop variant (C_gs across Vin)']; n = len(lab); kin, kdd = src['Vin'], src['Vdd']; jI = lab.index('i_Vin'); jd = lab.index('v_d')
def bvec(t):
    b = np.zeros(n); b[kin] = 1.0 + max(0.0, t - 1.0); b[kdd] = 5.0; return b
def run(meth, h, T=1.6, noise=0.0, seed=0):
    rng = np.random.default_rng(seed); x = np.linalg.solve(G, bvec(0.0)); t = 0.0; out = []; g = 2 - np.sqrt(2.0)
    for k in range(int(round(T / h))):
        if meth == 'BE': xn = np.linalg.solve(C / h + G, bvec(t + h) + C @ x / h)
        elif meth == 'TR': xn = np.linalg.solve(2 * C / h + G, (2 * C / h - G) @ x + bvec(t) + bvec(t + h))
        else:
            xg = np.linalg.solve(2 * C / (g * h) + G, (2 * C / (g * h) - G) @ x + bvec(t) + bvec(t + g * h))
            a1 = 1 / (g * (2 - g)); a0 = (1 - g) ** 2 / (g * (2 - g)); be = (1 - g) / (2 - g)
            xn = np.linalg.solve(C / (be * h) + G, bvec(t + h) + C @ (a1 * xg - a0 * x) / (be * h))
        if noise: xn = xn + noise * rng.uniform(-1, 1, n)
        x = xn; t += h; out.append((t, x[jI], x[jd]))
    return np.array(out)
print('\n== CV-loop variant, Vin ramps from t = 1 (slope 1): exact i_Vin jumps from 0 to -0.5. Error of i_Vin after the corner, h = 0.01')
for meth in ('TR', 'BE', 'TR-BDF2'):
    o = run(meth, 0.01); m = o[:, 0] > 1.0 + 1e-9; err = np.abs(o[m, 1] + 0.5)
    print(f'   {meth:8s} first step {err[0]:.3f}, step 5 {err[4]:.3f}, step 50 {err[49]:.3f}')
print('   the same run with every accepted state perturbed by +-1e-6 (a Newton tolerance), backward Euler: max error of i_Vin (index 2) and of v_d (index 1)')
ref = {}
for h in (1e-2, 1e-3, 1e-4):
    o0 = run('BE', h, T=0.9); o1 = run('BE', h, T=0.9, noise=1e-6)
    print(f'   h = {h:.0e}: |d i_Vin| = {np.abs(o1[:,1]-o0[:,1]).max():.2e}   |d v_d| = {np.abs(o1[:,2]-o0[:,2]).max():.2e}')

# ---------------------------------------------------------------- cost on a real design
print('\n== RAM128 (sky130, round-3 cache): the same tests on the patterns of C and G')
M = pickle.load(open('/home/claude/work/r3/netlists/cache_RAM128.pkl', 'rb'))
Cm = sp.csr_matrix(M['Cgnd'] + M['Cdev'] + M['Ccc']); Gm = sp.csr_matrix(M['Glin'] + M['Gdev']); n = Cm.shape[0]
t0 = time.time(); hasC = np.diff(Cm.indptr) > 0; rs = np.asarray(Cm.sum(axis=1)).ravel(); dg = Cm.diagonal()
ncomp, labc = connected_components(Cm, directed=False); grounded = np.bincount(labc, weights=(rs > 1e-9 * np.abs(dg)) & hasC, minlength=ncomp) > 0
size = np.bincount(labc, minlength=ncomp); floating = int(((~grounded) & (size > 1)).sum()); t1 = time.time()
print(f'   n = {n}; rows with no d/dt entry {int((~hasC).sum())}; capacitor-connected components {ncomp}, of which floating with more than one node {floating} '
      f'(each hides one algebraic row); topological pass {1e3*(t1-t0):.0f} ms')
t0 = time.time(); mt = maximum_bipartite_matching(Cm, perm_type='column'); spr = int((mt >= 0).sum()); t1 = time.time()
print(f'   structural rank of C {spr} of {n} ({1e3*(t1-t0):.0f} ms)')
W = (Gm != 0).astype(np.float64) * 2.0; W = W + (Cm != 0).astype(np.float64) * 0.0; W = sp.csr_matrix(W); Cp = (Cm != 0).astype(np.float64)
W = sp.csr_matrix(W.maximum(Cp * 2.0) - Cp)                           # weight 1 where sigma = 1, 2 where sigma = 0
class TO(Exception): pass
def onalarm(*a): raise TO()
signal.signal(signal.SIGALRM, onalarm); signal.alarm(40); t0 = time.time()
try:
    r, cidx = min_weight_full_bipartite_matching(W); signal.alarm(0)
    val = int((2 - np.asarray(W[r, cidx]).ravel()).sum())
    print(f'   signature method, highest-value transversal by sparse assignment: value (claimed degrees of freedom) {val} in {time.time()-t0:.1f} s')
except TO:
    print(f'   signature method: the sparse assignment did not finish in 40 s on {W.nnz} entries')
except Exception as ex:
    signal.alarm(0); print(f'   signature method: assignment failed ({type(ex).__name__}: {ex})')
