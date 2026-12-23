"""Check fast_stats against round 3's exact_stats (same permutation) on two cached round-3 designs, and time it."""
import sys, os, pickle, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *; import fast
R3 = '/home/claude/work/r3/netlists'
for name in sys.argv[1:]:
    M = pickle.load(open(f'{R3}/cache_{name}.pkl', 'rb')); A = A_of(M, 2e11)
    for how in ('AMD', 'ND'):
        t0 = time.time(); e = exact_stats(A, how); t1 = time.time(); f = fast.fast_stats(A, how, perm=e['perm'], keep=True); t2 = time.time()
        ok = all(e[k] == f[k] for k in ('F', 'S', 'depth', 'wmax')) and e['sdepth'] == f['sdepth_r3']
        print(f'{name} {how}: r3 exact F={e["F"]:.6e} S={e["S"]} depth={e["depth"]} sdepth={e["sdepth"]} widest={e["wmax"]} [{t1-t0:.1f}s] | fast same={ok} '
              f'sdepth(postorder-invariant)={f["sdepth"]} [{t2-t1:.1f}s]')
        if how == 'ND': fast.relax_table(f['parent'], f['cc'], label=f' ({name}, ND)')
