"""Build element lists (not matrices) of real sky130 designs with round 3's builder (spef_build4.py = spef_build.py with the
last line of build() changed to keep the Ckt), and pickle them so device values can be redrawn without re-parsing.
Run: python3 -I build_big.py <name>=<spef>,<def> ...   (cells library root fixed below)"""
import sys, os, time, pickle, resource
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, spef_build4 as sb
HERE = os.path.dirname(os.path.abspath(__file__)); CELLS = '/home/claude/work/r3/netlists/ext/sc_hd'
for arg in sys.argv[1:]:
    name, rest = arg.split('=', 1); spef, deff = rest.split(',')
    t0 = time.time(); print(f'[{name}]', flush=True)
    try:
        sb.build(spef, deff, CELLS)
    except Exception as e:
        import traceback; traceback.print_exc(); print(f'  FAILED {name}: {e!r}', flush=True); continue
    L = sb.LAST; c = L['ckt']
    d = dict(types=np.asarray(c.types, np.int8), r=tuple(np.asarray(a) for a in c.r), c=tuple(np.asarray(a) for a in c.c), m=tuple(np.asarray(a) for a in c.m),
             cells=L['cells'], spef=L['spef'], stat=L['stat'])
    pickle.dump(d, open(f'{HERE}/ckt_{name}.pkl', 'wb'), protocol=4)
    top = sorted(L['cells'].items(), key=lambda kv: -kv[1])[:8]
    print(f'  nodes {len(c.types)}, R {len(c.r[0])}, C {len(c.c[0])}, MOS {len(c.m[0])}; top cells {top}; built in {time.time()-t0:.1f} s; '
          f'max RSS {resource.getrusage(resource.RUSAGE_SELF).ru_maxrss/1e6:.2f} GB', flush=True)
    sb.LAST = None; del c, L, d
