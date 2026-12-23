"""Item 1b-d: duplicate-state, isomorphism and bypass statistics over a transient; then accelerated runs at matched accuracy.
   python3 -I p1_dedup.py <chain|ring|logic|ota|sram> <stats|acc>"""
import sys, time; sys.path.insert(0, '/home/claude/work/r3/prelayout')
import numpy as np, bench as B
U = np.uint64; P = [U(0x9E3779B97F4A7C15), U(0xC2B2AE3D27D4EB4F), U(0x165667B19E3779F9), U(0x27D4EB2F165667C5), U(0x85EBCA77C2B2AE63), U(0xFF51AFD7ED558CCD)]
QS = (0.0, 1e-6, 1e-4, 1e-3)

def setup(name, big):
    if name == 'chain': c = B.inv_chain(2000 if big else 400); return c, B.robust_op(c), 1.0e-9
    if name == 'ring':
        c = B.ring(101); x0 = np.where(np.arange(c.N) % 2 == 0, B.VDD, 0.0); return c, x0, 1.5e-9
    if name == 'logic': c = B.rand_logic(1000 if big else 300, tstop=1e-9); return c, B.robust_op(c), 1.0e-9
    if name == 'ota': c = B.ota_cascade(20); return c, B.robust_op(c, np.full(c.N, 0.6)), 20e-9
    if name == 'sram':
        c = B.sram(256 if big else 64); r = np.random.default_rng(5); x0 = np.zeros(c.N)
        for q, qb in c.q:
            b = r.integers(0, 2); x0[q] = B.VDD * b; x0[qb] = B.VDD * (1 - b)
        ok, x, k = B.dc_newton(c, x0, c.vk(0.0), clamp=('node', 0.3)); assert ok; return c, x, 1.2e-9

def hsh(V, q, grp):
    k = (np.round(V / q).astype(np.int64) if q > 0 else np.ascontiguousarray(V).view(np.int64)).astype(U)
    return k[0] * P[0] ^ k[1] * P[1] ^ k[2] * P[2] ^ (grp.astype(U) * P[3])

class Stats:
    def __init__(s, c):
        s.c = c; s.tot = 0; s.first = 0; s.calls = 0; s.hitE = 0; s.hitF = 0; s.vE = None; s.act = 0
        s.u = {q: 0 for q in QS}; s.comb = {q: 0 for q in QS}; s.cu = {q: 0 for q in QS}; s.ch = 0; s.h1 = None; s.h0 = None
    def lat(s, V, V0): return (np.abs(V - V0) <= 1e-3 * np.maximum(np.abs(V), np.abs(V0)) + 1e-6).all(0)
    def __call__(s, vg, vd, vs, deriv):
        if not deriv: return
        c = s.c; V = np.stack([vg, vd, vs]); k = c.iterk; M = c.M; s.tot += M; s.calls += 1; s.first += M * (k == 1)
        if s.vE is None: s.vE = V.copy(); s.vF = V.copy(); needF = np.ones(M, bool)
        else:
            l = s.lat(V, s.vE) & (k >= 2); s.hitE += l.sum(); s.vE[:, ~l] = V[:, ~l]
            l = s.lat(V, s.vF); s.hitF += l.sum(); s.vF[:, ~l] = V[:, ~l]; needF = ~l
        for q in QS:
            h = hsh(V, q, c.grp); s.u[q] += len(np.unique(h)); s.comb[q] += len(np.unique(h[needF]))
            for kind, idx in c.cellidx.items():
                hc = np.zeros(len(idx), U)
                for j in range(idx.shape[1]): hc = hc * P[4] + h[idx[:, j]]
                s.cu[q] += len(np.unique(hc)) * idx.shape[1]
                if q == 1e-4 and k == 1:
                    if s.h1 is None or not np.array_equal(hc, s.h1.get(kind)):
                        s.h0 = dict(s.h1) if s.h1 else {}; s.h1 = s.h1 or {}; s.h1[kind] = hc
                    if kind in s.h0: s.ch += len(np.unique(hc * P[5] + s.h0[kind])) * idx.shape[1]
                    else: s.ch += len(hc) * idx.shape[1]

name, what = sys.argv[1], sys.argv[2]; t0 = time.perf_counter()
c, x0, tstop = setup(name, what == 'stats'); probe = np.linspace(0, c.N - 1, 16).astype(int)
if what == 'stats':
    st = Stats(c); c.hook = st; r = B.tran(c, x0, tstop, probe=probe); c.hook = None; n = r['cnt']; T = st.tot
    print('%s: devices %d unknowns %d | steps %d rejected %d iterations %d (%.2f per attempt)' % (name, c.M, c.N, n['steps'], n['rej'], n['it'], n['it'] / (n['steps'] + n['rej'])))
    print('  first-iterate share of evaluations %.3f | bypass hit, ESpice rule (iter>=2) %.3f | bypass hit if the first iterate were eligible %.3f' % (st.first / T, st.hitE / T, st.hitF / T))
    for q in QS:
        print('  q=%-7g  device-state duplicates %.4f | cell-state duplicates %.4f | left to evaluate after bypass(all iterates)+dedup %.4f' % (q, 1 - st.u[q] / T, 1 - st.cu[q] / T, st.comb[q] / T))
    f1 = st.first; print('  cells equal in state AND in previous-step state (q=1e-4, first iterates): duplicates %.4f' % (1 - st.ch / f1))
else:
    ref = B.tran(c, x0, tstop, lte=(0.05 if name == "logic" else 0.02), reltol=1e-5, probe=probe)
    def err(r): return max(np.max(np.abs(r['x'][:, j] - np.interp(r['t'], ref['t'], ref['x'][:, j]))) for j in range(len(probe)))
    print('%s: devices %d; reference steps %d' % (name, c.M, ref['cnt']['steps']))
    for lab, acc in (('none', None), ('bypass iter>=2', dict(byp=(1e-3, 1e-6))), ('bypass incl. first', dict(byp=(1e-3, 1e-6), first=True)),
                     ('dedup exact bits', dict(dq=0.0)), ('dedup q=1e-4', dict(dq=1e-4)), ('dedup q=1e-3', dict(dq=1e-3)),
                     ('bypass first + dedup 1e-4', dict(byp=(1e-3, 1e-6), first=True, dq=1e-4)), ('bypass(1e-4,1e-7) first + dedup 1e-5', dict(byp=(1e-4, 1e-7), first=True, dq=1e-5))):
        c.acc = acc; c.mem = None
        try:
            r = B.tran(c, x0, tstop, probe=probe); n = r['cnt']
            print('  %-38s device evaluations %8.1f x M (%.3f of none) | iterations %5d steps %4d rej %3d fail %d | max err vs reference %.2e V' % (lab, n['Ef'], n['Ef'] / (base if acc else n['Ef']), n['it'], n['steps'], n['rej'], n['fail'], err(r)))
            if acc is None: base = n['Ef']
        except RuntimeError as e: print('  %-38s FAILED: %s' % (lab, e))
print('  [%.1f s]' % (time.perf_counter() - t0))
