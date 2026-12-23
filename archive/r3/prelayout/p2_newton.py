"""Item 2: Newton-level modes at matched accuracy.  python3 -I p2_newton.py <ring|logic|ota|chain>"""
import sys, time; sys.path.insert(0, '/home/claude/work/r3/prelayout')
import numpy as np, bench as B
name = sys.argv[1]; t0 = time.perf_counter()
if name == 'ring': c = B.ring(21); x0 = np.where(np.arange(c.N) % 2 == 0, B.VDD, 0.0); tstop = 0.35e-9
elif name == 'logic': c = B.rand_logic(100, tstop=0.8e-9); x0 = B.robust_op(c); tstop = 0.8e-9
elif name == 'ota': c = B.ota_cascade(8, tstop=10e-9); x0 = B.robust_op(c, np.full(c.N, 0.6)); tstop = 10e-9
else: c = B.inv_chain(100); x0 = B.robust_op(c); tstop = 0.45e-9
probe = np.linspace(0, c.N - 1, 12).astype(int)
ref = B.tran(c, x0, tstop, lte=(1e-2 if name == "logic" else 3e-3), reltol=1e-6, probe=probe)
def err(r): return max(np.max(np.abs(r['x'][:, j] - np.interp(r['t'], ref['t'], ref['x'][:, j]))) for j in range(len(probe)))
print('%s: devices %d unknowns %d, reference steps %d' % (name, c.M, c.N, ref['cnt']['steps']))
print('%-10s %4s %5s | %6s %5s %6s %6s %6s %6s %5s | %9s | %8s %8s' % ('mode', 'pred', 'lte', 'steps', 'rej', 'Efull', 'Eval', 'LU', 'solve', 'fail', 'err V', 'cost.37', 'cost.62'))
rows = {}
for lte in (1.0, 0.1):
    for mode, pred in (('ng', 0), ('ng', 1), ('ng', 2), ('acc1', 2), ('cconf', 1), ('cconf', 2), ('chord', 2), ('broyden', 2), ('anderson', 2), ('oneiter', 2)):
        try:
            r = B.tran(c, x0, tstop, mode=mode, pred=pred, lte=lte, probe=probe); n = r['cnt']; e = err(r)
            rows[(mode, pred, lte)] = (e, n['Ef'] + 0.37 * n['Ev'], n['Ef'] + 0.62 * n['Ev'])
            print('%-10s %4d %5.2f | %6d %5d %6d %6d %6d %6d %5d | %9.2e | %8.0f %8.0f' % (mode, pred, lte, n['steps'], n['rej'], n['Ef'], n['Ev'], n['LU'], n['S'], n['fail'], e, n['Ef'] + 0.37 * n['Ev'], n['Ef'] + 0.62 * n['Ev']))
        except RuntimeError as ex: print('%-10s %4d %5.2f | FAILED %s' % (mode, pred, lte, ex))
# cost at the baseline's accuracy by log-log interpolation between the two tolerances
e0, c0, d0 = rows[('ng', 0, 1.0)]
print('cost at the error of ng/pred0/lte=1 (%.2e V), relative to it (rho=0.37 | rho=0.62):' % e0)
for mode, pred in (('ng', 1), ('ng', 2), ('acc1', 2), ('cconf', 1), ('cconf', 2), ('chord', 2), ('broyden', 2), ('anderson', 2), ('oneiter', 2)):
    if (mode, pred, 1.0) in rows and (mode, pred, 0.1) in rows:
        (ea, ca, da), (eb, cb, db) = rows[(mode, pred, 1.0)], rows[(mode, pred, 0.1)]
        if ea == eb: continue
        s = (np.log(e0) - np.log(ea)) / (np.log(eb) - np.log(ea)); s = min(max(s, -0.5), 1.5)
        print('  %-9s pred %d: %.2f | %.2f   (own error at lte=1: %.2e)' % (mode, pred, np.exp(np.log(ca) + s * (np.log(cb) - np.log(ca))) / c0, np.exp(np.log(da) + s * (np.log(db) - np.log(da))) / d0, ea))
print('[%.1f s]' % (time.perf_counter() - t0))
