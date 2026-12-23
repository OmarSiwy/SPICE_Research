import sys, time; sys.path.insert(0, '/home/claude/work/r3/prelayout')
import numpy as np, bench as B
# derivative check
r = np.random.default_rng(0); n = 2000
vg, vd, vs = r.uniform(-0.2, 1.4, (3, n)); kp = np.full(n, B.KPN); W = np.full(n, 1e-6); L = np.full(n, 1e-7)
ids, g, Q, C = B.mos_eval(vg, vd, vs, kp, W, L); e = 1e-6; worst = 0
for j, dv in enumerate(np.eye(3)):
    ip, _, Qp, _ = B.mos_eval(vg + e * dv[0], vd + e * dv[1], vs + e * dv[2], kp, W, L, False)
    im, _, Qm, _ = B.mos_eval(vg - e * dv[0], vd - e * dv[1], vs - e * dv[2], kp, W, L, False)
    fd = (ip - im) / (2 * e); worst = max(worst, np.max(np.abs(fd - g[j]) / (np.abs(g[j]) + 1e-9)))
    for a in range(3):
        fd = (Qp[a] - Qm[a]) / (2 * e); worst = max(worst, np.max(np.abs(fd - C[a][j]) / (np.abs(C[a][j]) + 1e-18)))
print('max rel derivative error vs central FD', worst)
n = 20000; vg, vd, vs = r.uniform(-0.2, 1.4, (3, n)); kp = np.full(n, B.KPN); W = np.full(n, 1e-6); L = np.full(n, 1e-7)
for dflag in (True, False):
    t0 = time.perf_counter()
    for _ in range(50): B.mos_eval(vg, vd, vs, kp, W, L, dflag)
    print('deriv', dflag, 'ns/instance', (time.perf_counter() - t0) / 50 / n * 1e9)
c = B.inv_chain(200); t0 = time.perf_counter(); x = B.robust_op(c); print('chain200 op', time.perf_counter() - t0, 'resid', B.dc_resid(c, x, c.vk(0)), x[:4])
t0 = time.perf_counter(); r0 = B.tran(c, x, 1.2e-9); print('tran ng', time.perf_counter() - t0, r0['cnt'])
for mode, pred in (('ng', 2), ('acc1', 2), ('cconf', 2), ('chord', 2), ('broyden', 2), ('anderson', 2), ('oneiter', 2)):
    t0 = time.perf_counter(); r1 = B.tran(c, x, 1.2e-9, mode=mode, pred=pred); print(mode, pred, round(time.perf_counter() - t0, 2), r1['cnt'])
