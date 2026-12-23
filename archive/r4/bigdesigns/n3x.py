"""Why N3 fails where it fails, and two repairs.
Finding (diag_n3.py): the dominant vectors of T^-1 E live on a handful of nodes inside ONE cell (flop / latch internals).
N3 lumps every gate capacitor, including those whose two ends are in the same strongly connected block of T.
  predictor  : Miller loop gain per transistor, L = max_{x in d,s} (gm / T[x,x]) (alpha Cg / T[g,g]); growth rate of
               T^-1 E by power iteration, before and after the repair
  N3i (G2)   : keep every dropped capacitor entry whose two ends lie in the same block of T (blocks unchanged, exact inside)
  N3m        : additionally keep the gate capacitors of transistors with L > theta (their blocks merge)
Cost model as N3: sum of block factors F_bd + g (S_bd + off-block entries + mesh solve + nnz A) + g^2 n, against the
nested-dissection direct solve. Run: python3 -I n3x.py <name> draws=0,3 [theta=1] [alpha=2e11]"""
import sys, os, json, pickle, time, resource
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
import fast
from run_design import assemble2, blocks, one_way, DRAWS
HERE = os.path.dirname(os.path.abspath(__file__))
name = sys.argv[1]; kw = dict(a.split('=') for a in sys.argv[2:]); alpha = float(kw.get('alpha', 2e11)); theta = float(kw.get('theta', 1.0))
D = pickle.load(open(f'{HERE}/ckt_{name}.pkl', 'rb')); R = json.load(open(f'{HERE}/out_{name}_2e+11_struct.json'))
stt = R['stats']; b = R['best']; sF, sG = stt[f'full|{b["full"]}'], stt[f'mesh block|{b["G"]}']; full = sF['F'] + sF['S']; P = np.load(f'{HERE}/perm_{name}_2e+11.npz')
out = []
for dr in [int(x) for x in kw.get('draws', '0,3').split(',')]:
    t1 = time.time(); M = assemble2(D, *DRAWS[dr]); A, iG, iL, ALL, A2, A3, PGG = blocks(M, alpha); n = A.shape[0]; nL = iL.size
    pos = np.full(n, -1, np.int64); pos[iL] = np.arange(nL); dv = M['dev']; d, g, s, gm, cg = dv['d'], dv['g'], dv['s'], dv['gm'], dv['cg']
    Td = np.abs(A3.diagonal())
    def at(x):
        p = np.where(x >= 0, pos[np.maximum(x, 0)], -1); return np.where(p >= 0, Td[np.maximum(p, 0)], np.inf), p
    Tg, pg = at(g); Tdd, pd_ = at(d); Tss, ps = at(s)
    L = np.maximum(gm / Tdd, gm / Tss) * (alpha * cg / Tg); L[~np.isfinite(L)] = 0.0
    rec = dict(draw=dr, alpha=alpha, L=dict(p99=float(np.percentile(L, 99)), max=float(L.max()), n_gt1=int((L > 1).sum()), f_gt1=float((L > 1).mean())))
    E3 = (ALL - A3).tocoo(); ow, _, lab = one_way(A3); same = lab[E3.row] == lab[E3.col]
    Ei = sp.coo_matrix((E3.data[same], (E3.row[same], E3.col[same])), shape=(nL, nL)).tocsc(); rec['intra_share'] = float(same.mean())
    hot = L > theta; rr, cc_, vv = [], [], []
    for a_, b_ in ((pg, pd_), (pg, ps)):
        ok = hot & (a_ >= 0) & (b_ >= 0); rr += [a_[ok], b_[ok]]; cc_ += [b_[ok], a_[ok]]; vv += [-alpha * cg[ok], -alpha * cg[ok]]
    Ek = sp.coo_matrix((np.concatenate(vv), (np.concatenate(rr), np.concatenate(cc_))), shape=(nL, nL)).tocsc()
    Ekx = Ek - Ek.multiply(Ei != 0)        # hot entries not already kept as intra-block ones
    m = int(min(120, 1.0e9 / (16 * n))); AGL = A[iG][:, iL].tocsr(); solveG = factor(PGG, P['permG']); Aop = lambda v: A @ v
    rng = np.random.default_rng(1); bs = [rng.standard_normal(n) for _ in range(2 if n <= 200000 else 1)]
    line = f'  D{dr}: Miller L>1 devices {rec["L"]["n_gt1"]} ({100*rec["L"]["f_gt1"]:.2f}%), max {rec["L"]["max"]:.1f}; dropped entries inside a block: {100*rec["intra_share"]:.1f}%'
    for lab_, T in (('N3', A3), ('N3i', (A3 + Ei).tocsc()), ('N3m', (A3 + Ei + Ekx).tocsc())):
        ow2, BD, _ = one_way(T); sb = fast.fast_stats(BD, 'AMD'); lu = sla.splu(T, permc_spec='COLAMD'); Ex = (ALL - T).tocsr()
        v = np.random.default_rng(7).standard_normal(nL); v /= np.linalg.norm(v); gr = []
        for _ in range(24):
            v = lu.solve(Ex @ v); nv = np.linalg.norm(v); gr.append(nv); v /= max(nv, 1e-300)
        rate = float(np.exp(np.mean(np.log(np.maximum(gr[-8:], 1e-300)))))
        def Minv(v):
            y = np.empty(n); yL = lu.solve(v[iL]); y[iL] = yL; y[iG] = solveG(v[iG] - AGL @ yL); return y
        g6, g10 = [], []
        for bb in bs:
            x, gq, r, h = fgmres(Aop, bb, Minv, m=m); g6.append(its_to(h, 1e-6) or 999); g10.append(gq if h[-1] < 1e-10 else 999)
        gq = int(max(g10)); c = sb['F'] + gq * (sb['S'] + ow2['off'] + sG['S'] + A.nnz) + gq * gq * n
        rec[lab_] = dict(g6=int(np.median(g6)), g10=gq, gain=full / c if gq < 999 else 0.0, rate=rate, F=sb['F'], S=sb['S'], nblocks=ow2['nblocks'], largest=ow2['largest'], levels=ow2['levels'], wmax=sb['wmax'])
        line += f'\n      {lab_:4s}: blocks {ow2["nblocks"]}, largest {ow2["largest"]}, levels {ow2["levels"]}, F_bd={sb["F"]:.2e} S_bd={sb["S"]}; growth rate {rate:.2f}; its {rec[lab_]["g6"]}/{gq}; gain {rec[lab_]["gain"]:.1f}x'
        del lu
    print(line, f'[{time.time()-t1:.0f}s]', flush=True); out.append(rec)
fn = f'{HERE}/out_{name}_n3x.json'; old = json.load(open(fn)) if os.path.exists(fn) else []
json.dump(old + out, open(fn, 'w'), default=float)
print(f'[{name} n3x: max RSS {resource.getrusage(resource.RUSAGE_SELF).ru_maxrss/1e6:.2f} GB]')
