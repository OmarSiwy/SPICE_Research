"""Public circuit matrices that could be reached without the blocked hosts. Per matrix: size, pattern symmetry, largest
strongly connected block, exact counts under AMD and nested dissection on pattern(A+A^T), F/nnz(L+U) against ESpice's 2g+4
rule (g = 17 and 25), relaxed-supernode solve levels. Run: python3 -I mats.py <file.mtx|.mm> ..."""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
import fast, scipy.io
for path in sys.argv[1:]:
    t0 = time.time()
    try: A = sp.csc_matrix(scipy.io.mmread(path, spmatrix=True))
    except Exception:                 # files without the Matrix Market banner: "% comments", then "n m nnz", then 1-based triplets
        lines = [l for l in open(path) if l.strip() and not l.startswith('%')]; h = lines[0].split(); T = np.loadtxt(lines[1:], ndmin=2)
        v = T[:, 2] if T.shape[1] > 2 else np.ones(T.shape[0]); o = int(T[:, :2].min())
        A = sp.csc_matrix((v, (T[:, 0].astype(np.int64) - o, T[:, 1].astype(np.int64) - o)), shape=(int(h[0]), int(h[1])))
    n = A.shape[0]
    if A.shape[0] != A.shape[1]: print(f'[{os.path.basename(path)}] not square {A.shape}'); continue
    A.eliminate_zeros(); P = sp.csc_matrix((np.ones(A.nnz), A.indices, A.indptr), shape=A.shape)
    symm = float((P.multiply(P.T)).nnz / max(P.nnz, 1)); nc, lab = csg.connected_components(P, directed=True, connection='strong'); big = np.bincount(lab).max() / n
    print(f'[{os.path.basename(path)}] n={n} nnz={A.nnz} pattern symmetry {symm:.2f}; strongly connected blocks {nc}, largest holds {100*big:.1f}% of unknowns; dtype {A.dtype}')
    S = fast.sym_pattern(P); st = {h: fast.fast_stats(P, h, S=S, keep=True) for h in ('AMD', 'ND')}
    for h in st: print(fast.row('  whole matrix', st[h], A.nnz))
    best = min(st.values(), key=lambda s: s['F'] + s['S']); r = best['F'] / max(best['S'], 1)
    print(f'  best {best["how"]}: (F+S)/nnz(A) = {(best["F"]+best["S"])/A.nnz:.1f}; F/nnz(L+U) = {r:.1f} against 2g+4 = 38 (g=17) and 54 (g=25): {"above" if r > 54 else "between" if r > 38 else "below"}')
    if n >= 1000: fast.relax_table(best['parent'], best['cc'], Bs=(1, 16, 64, 256), leafNs=(0,), label=f' ({best["how"]})')
    print(f'  [{time.time()-t0:.1f} s]')
