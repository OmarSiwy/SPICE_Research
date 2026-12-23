"""Why N3 fails where it fails, and a repair (candidate G2).
Predictor: per transistor, the 'Miller loop gain' of the one-way block T (gate and coupling capacitors lumped):
    L = max over channel ends x in {d, s} of  (gm / T[x,x]) * (alpha * Cgx / T[g,g])
i.e. the stage's voltage gain as T sees it, times the fraction of the gate node's admittance that is the dropped gate
capacitor. L is the size of the loop that T ignores. Computed from stamps in O(devices).
Repair (N3m): keep the gate-capacitor entries of the transistors with L > theta in T (their stages merge into one block),
lump the rest as before; factor T by sparse LU; FGMRES on the exact matrix as before.
Run: python3 -I n3m.py <name> draws=0,3 [theta=1,0.3] [alpha=2e11]"""
import sys, os, json, pickle, time, resource
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
import fast
from run_design import assemble2, blocks, one_way, DRAWS
HERE = os.path.dirname(os.path.abspath(__file__))
name = sys.argv[1]; kw = dict(a.split('=') for a in sys.argv[2:]); alpha = float(kw.get('alpha', 2e11))
thetas = [float(x) for x in kw['theta'].split(',')] if 'theta' in kw else []
D = pickle.load(open(f'{HERE}/ckt_{name}.pkl', 'rb')); R = json.load(open(f'{HERE}/out_{name}_2e+11_struct.json'))
stt = R['stats']; b = R['best']; sF, sG = stt[f'full|{b["full"]}'], stt[f'mesh block|{b["G"]}']; full = sF['F'] + sF['S']; P = np.load(f'{HERE}/perm_{name}_2e+11.npz')
out = []
for dr in [int(x) for x in kw.get('draws', '0,1,2,3,4,5,6').split(',')]:
    t1 = time.time(); M = assemble2(D, *DRAWS[dr]); A, iG, iL, ALL, A2, A3, PGG = blocks(M, alpha); n = A.shape[0]
    pos = np.full(n, -1, np.int64); pos[iL] = np.arange(iL.size); dv = M['dev']; d, g, s, gm, cg = dv['d'], dv['g'], dv['s'], dv['gm'], dv['cg']
    Td = np.abs(A3.diagonal())
    def diag_at(x):
        p = np.where(x >= 0, pos[np.maximum(x, 0)], -1); return np.where(p >= 0, Td[np.maximum(p, 0)], np.inf), p
    Tg, pg = diag_at(g); Tdd, pd_ = diag_at(d); Tss, ps = diag_at(s)
    L = np.maximum(gm / Tdd, gm / Tss) * (alpha * cg / Tg); L[~np.isfinite(L)] = 0.0
    act = gm > 0
    rec = dict(draw=dr, alpha=alpha, L=dict(p50=float(np.median(L[act])) if act.any() else 0, p99=float(np.percentile(L, 99)), p999=float(np.percentile(L, 99.9)), max=float(L.max()),
               f_gt1=float((L > 1).mean()), f_gt03=float((L > .3).mean()), n_gt1=int((L > 1).sum()), n_gt3=int((L > 3).sum())))
    line = f'  D{dr}: Miller loop gain p99 {rec["L"]["p99"]:.2f} p99.9 {rec["L"]["p999"]:.2f} max {rec["L"]["max"]:.1f}; devices with L>1: {rec["L"]["n_gt1"]} ({100*rec["L"]["f_gt1"]:.2f}%), L>3: {rec["L"]["n_gt3"]}'
    if thetas:
        m = int(min(120, 1.0e9 / (16 * n))); AGL = A[iG][:, iL].tocsr(); solveG = factor(PGG, P['permG']); Aop = lambda v: A @ v
        rhs = np.random.default_rng(1).standard_normal(n)
    for th in thetas:
        hot = L > th; nL = iL.size
        def pairs(a, bb):
            ok = hot & (a >= 0) & (bb >= 0); return a[ok], bb[ok], cg[ok]
        rr, cc_, vv = [], [], []
        for a, bb in ((pg, pd_), (pg, ps)):
            x, y, v = pairs(a, bb); rr += [x, y]; cc_ += [y, x]; vv += [-alpha * v, -alpha * v]
        Ek = sp.coo_matrix((np.concatenate(vv), (np.concatenate(rr), np.concatenate(cc_))), shape=(nL, nL)).tocsc()
        T = (A3 + Ek).tocsc(); ow, _, _ = one_way(T)
        ss = min((fast.fast_stats(T, h) for h in ('AMD', 'ND')), key=lambda q: q['F'] + q['S'])
        rs = dict(theta=th, hot=int(hot.sum()), F=ss['F'], S=ss['S'], order=ss['how'], largest=ow['largest'], levels=ow['levels'], nblocks=ow['nblocks'], wmax=ss['wmax'])
        if ss['F'] < 6e9:
            solveL = factor(T, ss['perm'])
            def Minv(v):
                y = np.empty(n); yL = solveL(v[iL]); y[iL] = yL; y[iG] = solveG(v[iG] - AGL @ yL); return y
            x, gq, r, h = fgmres(Aop, rhs, Minv, m=m); g6 = its_to(h, 1e-6) or 999; g10 = gq if h[-1] < 1e-10 else 999
            c = ss['F'] + g10 * (ss['S'] + sG['S'] + A.nnz) + g10 * g10 * n; rs.update(g6=g6, g10=g10, gain=full / c if g10 < 999 else 0.0)
            del solveL
        rec.setdefault('n3m', []).append(rs)
        line += f'\n      N3m theta={th}: kept {rs["hot"]} devices; blocks {rs["nblocks"]}, largest {rs["largest"]}, block levels {rs["levels"]}; F={rs["F"]:.2e} S={rs["S"]} widest {rs["wmax"]}; its {rs.get("g6")}/{rs.get("g10")}; gain over ND direct {rs.get("gain", 0):.1f}x'
    print(line, f'[{time.time()-t1:.0f}s]', flush=True); out.append(rec)
fn = f'{HERE}/out_{name}_n3m.json'; old = json.load(open(fn)) if os.path.exists(fn) else []
json.dump(old + out, open(fn, 'w'), default=float)
print(f'[{name} n3m: max RSS {resource.getrusage(resource.RUSAGE_SELF).ru_maxrss/1e6:.2f} GB]')
