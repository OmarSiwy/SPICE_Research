"""Round 4 'bigdesigns': one real sky130 design (element list from build_big.py), device values redrawn per 'draw'.
  struct : draw D0. Orderings and exact counts of the full matrix (AMD, ND), relaxed-supernode inverted-block levels, the torn
           blocks (B1 cell block, N2 coupling-lumped cell block, mesh), B1/N2 fill kill ratios, N3 one-way block structure.
  kry    : per draw, FGMRES on the exact matrix to 1e-10 with the N3, N2, B1 preconditioners (numeric factors by SuperLU when
           they fit), plus predictors of N3's behaviour. Costs are multiply-add counts with orthogonalisation (g^2 n).
Run: python3 -I run_design.py <name> struct|kry [alpha=2e11] [draws=0,1,2,3] [n2cap=..] [b1cap=..] [sel=theta,...]
Draws: 0..2 seeds 0..2 at 15% of gates mid-transition (0 is round 3's); 3 = 50% (round 3's 'stress'); 4 = 2%;
       5 = seed 3 with lognormal(sigma 1) gm and gds and device capacitances x3; 6 = seed 4, lognormal(0.5), capacitances x0.3."""
import sys, os, pickle, json, time, resource
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
import fast
HERE = os.path.dirname(os.path.abspath(__file__))
DRAWS = {0: (0, .15, 0, 1), 1: (1, .15, 0, 1), 2: (2, .15, 0, 1), 3: (0, .5, 0, 1), 4: (0, .02, 0, 1), 5: (3, .15, 1.0, 3.0), 6: (4, .15, .5, .3)}


def assemble2(D, seed=0, f_sw=0.15, sig=0.0, cscale=1.0):
    """lib.Ckt.assemble with two extras: lognormal device-conductance spread and a device-capacitance scale. Junction
    capacitance is returned apart from gate capacitance so that the N3 block can be built without cancellation."""
    n = D['types'].size
    def pair(i, j, v):
        i = np.asarray(i, np.int64); j = np.asarray(j, np.int64); v = np.asarray(v, float)
        rows = np.concatenate([i, j, i, j]); cols = np.concatenate([i, j, j, i]); vals = np.concatenate([v, v, -v, -v])
        ok = (rows >= 0) & (cols >= 0)
        return sp.coo_matrix((vals[ok], (rows[ok], cols[ok])), shape=(n, n)).tocsc()
    ri, rj, rv = D['r']; Glin = pair(ri, rj, 1.0 / rv.astype(float))
    ci, cj, cv, cc = D['c']; cc = cc.astype(bool)
    Cgnd = pair(ci[~cc], cj[~cc], cv[~cc]); Ccc = pair(ci[cc], cj[cc], cv[cc])
    d, g, s, b = (np.asarray(a, np.int64) for a in D['m'][:4]); w = np.asarray(D['m'][4], float); isp = np.asarray(D['m'][5], bool)
    rng = np.random.default_rng(seed); u = rng.random(n + 3)
    ug = u[g]; sw = ug < f_sw; high = ug > (1 + f_sw) / 2
    on = np.where(isp, ~high, high) & ~sw
    gm = np.where(sw, 1e-3, np.where(on, 1e-4, 0.0)) * w
    gds = np.where(sw, 5e-5, np.where(on, 1e-3, 1e-9)) * w
    if sig > 0: gm = gm * np.exp(sig * rng.standard_normal(w.size)); gds = gds * np.exp(sig * rng.standard_normal(w.size))
    rows = np.concatenate([d, d, d, s, s, s]); cols = np.concatenate([g, d, s, g, d, s])
    vals = np.concatenate([gm, gds, -(gm + gds), -gm, -gds, gm + gds])
    ok = (rows >= 0) & (cols >= 0)
    Gdev = sp.coo_matrix((vals[ok], (rows[ok], cols[ok])), shape=(n, n)).tocsc()
    Cgate = (pair(g, s, 0.4e-15 * cscale * w) + pair(g, d, 0.4e-15 * cscale * w) + pair(g, b, 0.1e-15 * cscale * w)).tocsc()
    Cjunc = (pair(d, b, 0.3e-15 * cscale * w) + pair(s, b, 0.3e-15 * cscale * w)).tocsc()
    both = (ri >= 0) & (rj >= 0)
    Rg = sp.coo_matrix((np.ones(both.sum()), (ri[both], rj[both])), shape=(n, n))
    _, lab = csg.connected_components(Rg, directed=False)
    seeds = np.concatenate([ri[(rj == GND) | (rj == SUP)], rj[(ri == GND) | (ri == SUP)]]); seeds = seeds[seeds >= 0]
    isG = np.isin(lab, np.unique(lab[seeds])) if seeds.size else np.zeros(n, bool)
    dev = np.zeros(n, bool)
    for a in (d, g, s, b): dev[a[a >= 0]] = True
    kind = np.where(isG, 3, np.where(D['types'] == T_CELL, 2, np.where(dev, 1, 0)))
    return dict(Glin=Glin, Gdev=Gdev, Cgnd=Cgnd, Cdev=(Cgate + Cjunc).tocsc(), Cgate=Cgate, Cjunc=Cjunc, Ccc=Ccc, isG=isG, kind=kind, dev=dict(d=d, g=g, s=s, gm=gm, cg=0.4e-15 * cscale * w),
                counts=dict(n=n, R=len(rv), C=int((~cc).sum()), CC=int(cc.sum()), MOS=len(w)))


def blocks(M, alpha):
    isG = M['isG']; iG = np.where(isG)[0]; iL = np.where(~isG)[0]; dg = lambda C: sp.diags(C.diagonal())
    A = A_of(M, alpha)
    T2 = (M['Glin'] + M['Gdev'] + alpha * (M['Cgnd'] + M['Cdev'] + dg(M['Ccc']))).tocsc()
    T3 = (M['Glin'] + M['Gdev'] + alpha * (M['Cgnd'] + M['Cjunc'] + dg(M['Cgate']) + dg(M['Ccc']))).tocsc()
    PGG = (M['Glin'] + alpha * (M['Cgnd'] + M['Ccc']))[iG][:, iG].tocsc()
    return A, iG, iL, A[iL][:, iL].tocsc(), T2[iL][:, iL].tocsc(), T3[iL][:, iL].tocsc(), PGG


def one_way(A3):
    nc, lab = csg.connected_components(A3, directed=True, connection='strong'); sz = np.bincount(lab)
    co = A3.tocoo(); same = lab[co.row] == lab[co.col]
    BD = sp.coo_matrix((co.data[same], (co.row[same], co.col[same])), shape=A3.shape).tocsc(); off = int((~same).sum())
    E = np.unique(np.stack([lab[co.col[~same]], lab[co.row[~same]]], 1), axis=0)
    order = np.argsort(E[:, 0], kind='stable'); E = E[order]; ptr = np.searchsorted(E[:, 0], np.arange(nc + 1)); dst = E[:, 1].tolist()
    indeg = np.bincount(E[:, 1], minlength=nc).tolist(); L = [1] * nc; q = [i for i in range(nc) if indeg[i] == 0]; done = 0; pt = ptr.tolist()
    while q:
        a = q.pop(); done += 1
        for e in range(pt[a], pt[a + 1]):
            bb = dst[e]
            if L[bb] < L[a] + 1: L[bb] = L[a] + 1
            indeg[bb] -= 1
            if indeg[bb] == 0: q.append(bb)
    return dict(nblocks=int(nc), largest=int(sz.max()), in_big=float(sz[sz > 16].sum() / sz.sum()), levels=int(max(L)), acyclic=bool(done == nc), off=off), BD, lab


def main():
    name, stage = sys.argv[1:3]; kw = dict(a.split('=') for a in sys.argv[3:])
    alpha = float(kw.get('alpha', 2e11)); t0 = time.time()
    D = pickle.load(open(f'{HERE}/ckt_{name}.pkl', 'rb'))
    tag = f'{name}_{alpha:g}'
    rss = lambda: resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1e6
    if stage == 'struct':
        M = assemble2(D, *DRAWS[0]); A, iG, iL, ALL, A2, A3, PGG = blocks(M, alpha); n = A.shape[0]; kind = M['kind']
        kc = np.bincount(kind, minlength=4); cells = D['cells']; ncell = sum(v for k, v in cells.items() if 'sky130' in k and 'diode' not in k and 'decap' not in k and 'fill' not in k and 'tap' not in k)
        fam = lambda *keys: sum(v for k, v in cells.items() if any(q in k for q in keys)) / max(ncell, 1)
        res = dict(name=name, alpha=alpha, n=n, nnz=int(A.nnz), counts=M['counts'], kinds=kc.tolist(), mesh=int(iG.size),
                   cellmix=dict(logic_cells=ncell, tristate=fam('ebuf', 'einv'), latch=fam('dlx', 'dlclk'), flop=fam('__df', '__sdf', '__edf'), delaybuf=fam('dly')))
        print(f'[{name}] n={n} nnz(A)={A.nnz} elements={M["counts"]} | wire-interior {kc[0]}, device-terminal {kc[1]}, cell-internal {kc[2]}, mesh {kc[3]} | cell mix {res["cellmix"]}')
        st = {}
        for lab_, Mx, kd in (('full', A, kind), ('B1 cell block', ALL, None), ('N2 cell block', A2, None), ('mesh block', PGG, None)):
            S = fast.sym_pattern(Mx)
            for how in ('AMD', 'ND'):
                t1 = time.time(); s = fast.fast_stats(Mx, how, kind=kd, keep=(lab_ == 'full' and how == 'ND'), S=S); st[(lab_, how)] = s
                print(fast.row(lab_, s, Mx.nnz), f'[{time.time()-t1:.0f}s]')
        best = lambda l: min((st[(l, h)] for h in ('AMD', 'ND')), key=lambda s: s['F'] + s['S'])
        bf, bL, b2, bG = best('full'), best('B1 cell block'), best('N2 cell block'), best('mesh block'); nd = st[('full', 'ND')]
        print(f'  best full order {bf["how"]}; F by pivot kind (wire-interior, device-terminal, cell-internal, mesh) = {[round(x, 2) for x in bf["Fkind"]]}')
        print(f'  direct, best: F+S = {bf["F"]+bf["S"]:.3e} = {(bf["F"]+bf["S"])/A.nnz:.0f} x nnz(A); ND/AMD flops {st[("full","ND")]["F"]/st[("full","AMD")]["F"]:.2f}; F/nnz(L+U) = {bf["F"]/bf["S"]:.0f}')
        print(f'  kill ratios vs F_full(best): B1 cell block {bL["F"]/bf["F"]:.3f} (dead above 0.3); N2 cell block {b2["F"]/bf["F"]:.3f}; mesh factor {bG["F"]/bf["F"]:.5f}')
        rel = fast.relax_table(nd['parent'], nd['cc'], label=f' ({name}, full matrix, ND)')
        ow, BD, lab3 = one_way(A3); s3 = fast.fast_stats(BD, 'AMD')
        print(f'  N3 one-way block: {ow} | sum of block factors F={s3["F"]:.3e} S={s3["S"]} widest={s3["wmax"]}')
        res.update(stats={f'{k[0]}|{k[1]}': {q: v for q, v in s.items() if q not in ('perm', 'parent', 'cc')} for k, s in st.items()},
                   best=dict(full=bf['how'], L=bL['how'], n2=b2['how'], G=bG['how']), relax=rel, oneway=ow, s3=dict(F=s3['F'], S=s3['S'], wmax=s3['wmax']))
        np.savez(f'{HERE}/perm_{tag}.npz', permL=bL['perm'], perm2=b2['perm'], permG=bG['perm'])
        json.dump(res, open(f'{HERE}/out_{tag}_struct.json', 'w'), default=float)
    else:
        R = json.load(open(f'{HERE}/out_{name}_2e+11_struct.json')); P = np.load(f'{HERE}/perm_{name}_2e+11.npz')
        stt = R['stats']; b = R['best']; sF, sL, s2, sG, s3 = stt[f'full|{b["full"]}'], stt[f'B1 cell block|{b["L"]}'], stt[f'N2 cell block|{b["n2"]}'], stt[f'mesh block|{b["G"]}'], R['s3']
        full = sF['F'] + sF['S']; n2cap = float(kw.get('n2cap', 3e9)); b1cap = float(kw.get('b1cap', 3e9)); out = []
        sel = [float(x) for x in kw['sel'].split(',')] if 'sel' in kw else []
        for dr in [int(x) for x in kw.get('draws', '0,1,2,3').split(',')]:
            t1 = time.time(); M = assemble2(D, *DRAWS[dr]); A, iG, iL, ALL, A2, A3, PGG = blocks(M, alpha); n = A.shape[0]
            m = int(kw['m']) if 'm' in kw else int(min(120, 1.0e9 / (16 * n))); AGL = A[iG][:, iL].tocsr(); solveG = factor(PGG, P['permG']); Aop = lambda v: A @ v
            rng = np.random.default_rng(1); bs = [rng.standard_normal(n) for _ in range(2 if n <= 200000 else 1)]
            def mk(solveL):
                def Minv(v):
                    y = np.empty(n); yL = solveL(v[iL]); y[iL] = yL; y[iG] = solveG(v[iG] - AGL @ yL); return y
                return Minv
            def run(solveL):
                Minv = mk(solveL); g6, g10 = [], []
                for bb in bs:
                    x, g, r, h = fgmres(Aop, bb, Minv, m=m); g6.append(its_to(h, 1e-6) or 999); g10.append(g if h[-1] < 1e-10 else 999)
                return int(np.median(g6)), int(max(g10)), g10
            rec = dict(draw=dr, alpha=alpha, m=m)
            # ---- predictors for N3: capacitive coupling dropped from each cell-block row, over the kept diagonal
            E3 = (ALL - A3).tocsr(); dia = np.abs(A3.diagonal()); rho = np.asarray(abs(E3).sum(1)).ravel() / np.maximum(dia, 1e-300)
            E2 = (ALL - A2).tocsr(); rho2 = np.asarray(abs(E2).sum(1)).ravel() / np.maximum(np.abs(A2.diagonal()), 1e-300)
            rec['rho3'] = dict(med=float(np.median(rho)), p90=float(np.percentile(rho, 90)), p99=float(np.percentile(rho, 99)), f50=float((rho > .5).mean()), f90=float((rho > .9).mean()))
            rec['rho2'] = dict(med=float(np.median(rho2)), p90=float(np.percentile(rho2, 90)), f50=float((rho2 > .5).mean()), f90=float((rho2 > .9).mean()))
            lu3 = sla.splu(A3, permc_spec='COLAMD'); s3solve = lambda v: lu3.solve(v)
            v = np.random.default_rng(7).standard_normal(iL.size); v /= np.linalg.norm(v); gr = []
            for _ in range(24):
                v = s3solve(E3 @ v); nv = np.linalg.norm(v); gr.append(nv); v /= nv
            rec['pow3'] = float(np.exp(np.mean(np.log(gr[-10:]))))
            g6, g, allg = run(s3solve); per = s3['S'] + R['oneway']['off'] + sG['S'] + A.nnz; c = s3['F'] + g * per + g * g * n
            rec['N3'] = dict(g6=g6, g10=g, all=allg, gain=full / c if g < 999 else 0.0)
            line = f'  D{dr} {DRAWS[dr]} m={m}: N3 its {g6}/{g} gain {rec["N3"]["gain"]:.1f}x | rho3 med/p90/f>0.5/f>0.9 = {rec["rho3"]["med"]:.2f}/{rec["rho3"]["p90"]:.2f}/{rec["rho3"]["f50"]:.2f}/{rec["rho3"]["f90"]:.3f} power-rate {rec["pow3"]:.2f}'
            del lu3
            for th in sel:      # N3 with selective lumping: rows whose dropped coupling exceeds th of the diagonal keep their capacitive entries
                hot = rho > th; keep = E3.tocoo(); kmask = hot[keep.row] | hot[keep.col]
                Ek = sp.coo_matrix((keep.data[kmask], (keep.row[kmask], keep.col[kmask])), shape=E3.shape).tocsc()
                # put the lumped diagonal back for kept entries so that T stays the exact matrix on those couplings
                Ts = (A3 + Ek).tocsc()
                ow, BD, _ = one_way(Ts); ss = min((fast.fast_stats(Ts, h) for h in ('AMD', 'ND')), key=lambda s: s['F'] + s['S'])
                rs = dict(theta=th, hot=float(hot.mean()), kept=int(kmask.sum()), F=ss['F'], S=ss['S'], largest=ow['largest'], levels=ow['levels'])
                if ss['F'] < n2cap:
                    g6, g, allg = run(factor(Ts, ss['perm'])); c = ss['F'] + g * (ss['S'] + sG['S'] + A.nnz) + g * g * n; rs.update(g6=g6, g10=g, gain=full / c if g < 999 else 0.0)
                rec.setdefault('sel', []).append(rs)
                line += f' | N3s(th={th}): hot {rs["hot"]:.3f} F={ss["F"]:.2e} largest {ow["largest"]} its {rs.get("g6")}/{rs.get("g10")} gain {rs.get("gain", 0):.1f}x'
            if s2['F'] <= n2cap:
                g6, g, allg = run(factor(A2, P['perm2'])); c = s2['F'] + g * (s2['S'] + sG['S'] + A.nnz) + g * g * n
                rec['N2'] = dict(g6=g6, g10=g, all=allg, gain=full / c if g < 999 else 0.0); line += f' | N2 its {g6}/{g} gain {rec["N2"]["gain"]:.1f}x'
            if sL['F'] <= b1cap:
                g6, g, allg = run(factor(ALL, P['permL'])); c = sL['F'] + g * (sL['S'] + sG['S'] + A.nnz) + g * g * n
                rec['B1'] = dict(g6=g6, g10=g, all=allg, gain=full / c if g < 999 else 0.0); line += f' | B1 its {g6}/{g} gain {rec["B1"]["gain"]:.1f}x'
            print(line, f'[{time.time()-t1:.0f}s, rss {rss():.2f} GB]'); out.append(rec)
        fn = f'{HERE}/out_{tag}_kry{kw.get("tag", "")}.json'; old = json.load(open(fn)) if os.path.exists(fn) else []
        json.dump(old + out, open(fn, 'w'), default=float)
    print(f'[{name} {stage}: {time.time()-t0:.0f} s, max RSS {rss():.2f} GB]')

if __name__ == '__main__': main()
