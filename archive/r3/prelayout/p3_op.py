"""Item 3: hard operating points.  python3 -I p3_op.py <circuit>   (counts: device evaluations / M = full-evaluation equivalents)"""
import sys, time; sys.path.insert(0, '/home/claude/work/r3/prelayout')
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as spla, bench as B
np.seterr(all='ignore')
Z = lambda c: np.zeros(c.N)
def E(c): return (c.cnt['Ef'] + c.cnt['Ev']) / c.M

def fetlim(vnew, vold, vto):
    vtsthi = np.abs(2 * (vold - vto)) + 2; vtstlo = np.abs(vold - vto) + 1; vtox = vto + 3.5; delv = vnew - vold; dn = delv <= 0
    a = np.where(vnew >= vtox, np.where(-delv > vtstlo, vold - vtstlo, vnew), np.maximum(vnew, vto + 2))
    b = np.where(delv >= vtsthi, vold + vtsthi, vnew)
    cc = np.where(dn, np.maximum(vnew, vto - 0.5), np.minimum(vnew, vto + 4))
    dd = np.where(dn, np.where(-delv > vtsthi, vold - vtsthi, vnew), np.where(vnew <= vto + 0.5, np.where(delv > vtstlo, vold + vtstlo, vnew), vto + 0.5))
    return np.where(vold >= vto, np.where(vold >= vtox, np.where(dn, a, b), cc), dd)
def limvds(vnew, vold):
    hi = np.where(vnew > vold, np.minimum(vnew, 3 * vold + 2), np.where(vnew < 3.5, np.maximum(vnew, 2), vnew))
    return np.where(vold >= 3.5, hi, np.where(vnew > vold, np.minimum(vnew, 4), np.maximum(vnew, -0.5)))
def tolok(d, a, b): return np.all(np.abs(d) <= 1e-3 * np.maximum(np.abs(a), np.abs(b)) + 1e-6)

def m_plain(c, vk): return B.dc_newton(c, Z(c), vk)[:2]
def m_scale(c, vk): return B.dc_newton(c, Z(c), vk, clamp=('scale', 2 * B.VDD))[:2]
def m_node(c, vk): return B.dc_newton(c, Z(c), vk, clamp=('node', 0.3))[:2]
def m_fetlim(c, vk, itmax=100):
    x = Z(c); _, vg, vd, vs = c.devv(x, vk); go = vg - vs; do = vd - vs; vl = [vg, vd, vs]
    for k in range(itmax):
        F, _, Gd, _ = c.ev(x, vk, True, vlim=vl); d = -c.lu(Gd).solve(F); xn = x + d
        if not np.all(np.isfinite(xn)): return False, x
        _, g, dd, s = c.devv(xn, vk); gl = fetlim(g - s, go, B.VT0); dl = limvds(dd - s, do)
        lim = max(np.abs(gl - (g - s)).max(), np.abs(dl - (dd - s)).max()); vl = [s + gl, s + dl, s]; go = gl; do = dl
        if lim < 1e-9 and tolok(d, x, xn): return True, xn
        x = xn
    return False, x
def m_a7(c, vk, itmax=100, inner=3):
    N = c.N; x = Z(c); _, vg, vd, vs = c.devv(x, vk); vl = [vg, vd, vs]; dn = np.minimum(c.Td, N - 1); sn = np.minimum(c.Ts, N - 1)
    for k in range(itmax):
        F, _, Gd, _ = c.ev(x, vk, True, vlim=vl); ids0, g = c.last; d = -c.lu(Gd).solve(F); xn = x + d
        if not np.all(np.isfinite(xn)): return False, x
        _, gN, dN, sN = c.devv(xn, vk); ilin = ids0 + g[0] * (gN - vl[0]) + g[1] * (dN - vl[1]) + g[2] * (sN - vl[2]); Jd = Gd[c.pD]
        kd = np.where(c.Td < N, 1 / np.maximum(Jd[dn] - g[1], 1e-15), 0.0); ks = np.where(c.Ts < N, 1 / np.maximum(Jd[sn] + g[2], 1e-15), 0.0)
        kap = np.minimum(kd + ks, 1e12); v0 = dN - sN; tgt = v0 + kap * ilin; v = v0.copy()
        for j in range(inner):
            ij, gj, _, _ = c.raw(gN, sN + v, sN, True); v = v - np.clip((v + kap * ij - tgt) / (1 + kap * np.maximum(gj[1], 0)), -1.0, 1.0)
        lim = np.abs(v - v0); vl = [gN, sN + v, sN]
        if np.all(lim <= 1e-3 * np.abs(v0) + 1e-6) and tolok(d, x, xn): return True, xn
        x = xn
    return False, x
def m_gmin(c, vk):
    x = Z(c); g = 1e-2; fac = 10.0; gok = None
    for _ in range(80):
        ok, xn, k = B.dc_newton(c, x, vk, gmin=g)
        if ok:
            x = xn; gok = g
            if g <= 1e-12: return True, x
            g = max(g / fac, 1e-12)
        else:
            fac = np.sqrt(fac)
            if fac < 1.15 or gok is None: return False, x
            g = max(gok / fac, 1e-12)
    return False, x
def m_src(c, vk):
    x = Z(c); lam = 0.0; dl = 0.1
    for _ in range(200):
        l2 = min(1.0, lam + dl); ok, xn, k = B.dc_newton(c, x, vk, scale=l2, itmax=50)
        if ok:
            x = xn; lam = l2; dl = min(dl * 2, 0.5)
            if lam >= 1.0: return True, x
        else:
            dl /= 4
            if dl < 1e-5: return False, x
    return False, x
def m_ptran(c, vk, tau=1e-12, maxit=400):
    x = Z(c); Fp = None
    for k in range(maxit):
        F, Q, Gd, Cd = c.ev(x, vk, True); fn = np.abs(F).max()
        if Fp is not None: tau *= min(4.0, max(0.25, Fp / max(fn, 1e-300)))
        Fp = fn; d = -c.lu(Gd + Cd / tau).solve(F)
        if not np.all(np.isfinite(d)): return False, x
        xn = x + d
        if tau > 1e-5 and tolok(d, x, xn): return B.dc_newton(c, xn, vk)[:2]
        x = xn
    return False, x
def m_arc(c, vk, g0=1e-3, maxev=500):
    N = c.N; ok, x, k = B.dc_newton(c, Z(c), vk, gmin=g0); ev = k
    if not ok: return False, x
    lam = 0.0; tx = np.zeros(N); tl = 1.0; ds = 0.05; w = 1.0 / N
    while ev < maxev:
        xp = x + ds * tx; lp = lam + ds * tl; xc = xp.copy(); lc = lp; good = False
        for it in range(8):
            F, _, Gd, _ = c.ev(xc, vk, True, gmin=1e-12 + max(1 - lc, 0.0) * g0); ev += 1
            A = sp.bmat([[c.mat(Gd), sp.csc_matrix((-g0 * xc)[:, None])], [sp.csc_matrix((w * tx)[None, :]), sp.csc_matrix([[tl]])]], format='csc')
            try: lu = spla.splu(A); dz = lu.solve(-np.concatenate([F, [w * tx @ (xc - xp) + tl * (lc - lp)]]))
            except RuntimeError: break
            if not np.all(np.isfinite(dz)): break
            xc = xc + dz[:N]; lc = lc + dz[N]
            if np.abs(dz[:N]).max() < 1e-6 + 1e-4 * np.abs(xc).max() and abs(dz[N]) < 1e-6: good = True; break
        if not good:
            ds /= 2
            if ds < 1e-8: return False, x
            continue
        t = lu.solve(np.concatenate([np.zeros(N), [1.0]])); t /= np.sqrt(w * t[:N] @ t[:N] + t[N] ** 2)
        if lc >= 1.0:
            xf = x + (xc - x) * (1 - lam) / (lc - lam); return B.dc_newton(c, xf, vk)[:2]
        tx, tl, x, lam = t[:N], t[N], xc, lc; ds = min(ds * 2, 4.0) if it <= 2 else (ds / 2 if it >= 5 else ds)
    return False, x
def m_wave(c, vk, iters=30):
    x, ne, L, big = B.wave_init(c, Z(c), vk, iters=iters); c.cnt['Ef'] += ne * c.M; m_wave.info = (L, big)
    return B.dc_newton(c, x, vk)[:2]
def m_wave1(c, vk): return m_wave(c, vk, 1)
def m_wave2(c, vk): return m_wave(c, vk, 2)

def deflate(c, vk, starts, maxroots=6, itmax=200):
    roots = []; its = []
    for trial in range(maxroots):
        found = False
        for x0 in starts:
            x = x0.copy()
            for k in range(1, itmax + 1):
                F, _, Gd, _ = c.ev(x, vk, True)
                try: dN = -c.lu(Gd).solve(F)
                except RuntimeError: break
                s = 0.0
                for r in roots:
                    dx = x - r; n2 = dx @ dx + 1e-300; s += (-2 * dx / (n2 * n2)) @ dN / (1 / n2 + 1)
                d = dN / (1 - s) if abs(1 - s) > 1e-12 else dN; mx = np.abs(d).max()
                if not np.isfinite(mx): break
                if mx > 0.3: d = d * (0.3 / mx)
                x = x + d
                if mx < 1e-8 and np.abs(c.ev(x, vk, False)[0]).max() < 1e-10 and all(np.abs(x - r).max() > 1e-4 for r in roots):
                    roots.append(x.copy()); its.append(k); found = True; break
            if found: break
        if not found: break
    return roots, its

name = sys.argv[1]; t0 = time.perf_counter()
mk = dict(chain50=lambda: B.inv_chain(50), chain200=lambda: B.inv_chain(200), chain2000=lambda: B.inv_chain(2000), logic1000=lambda: B.rand_logic(1000),
          ring51=lambda: B.ring(51), sram256=lambda: B.sram(256), betamult=lambda: B.betamult(), ota20=lambda: B.ota_cascade(20), stack12=lambda: B.stack(12))
if name == 'deflate':
    for nm, c in (('sram cell', B.sram(1)), ('betamult', B.betamult()), ('ring3', B.ring(3)), ('sram x3', B.sram(3))):
        vk = c.vk(0.0); r = np.random.default_rng(0); starts = [Z(c), np.full(c.N, B.VDD / 2), np.full(c.N, B.VDD)] + [r.uniform(0, B.VDD, c.N) for _ in range(5)]
        roots, its = deflate(c, vk, starts, maxroots=30 if nm == 'sram x3' else 6)
        print('%-10s unknowns %2d: %d distinct solutions, deflated-Newton iterations per solution %s' % (nm, c.N, len(roots), its[:12]))
        for x in roots[:5]: print('      x =', np.round(x[:6], 4), ' |F|max %.1e' % B.dc_resid(c, x, vk))
else:
    c = mk[name](); vk = c.vk(0.0); out = []
    for lab, f in (('plain', m_plain), ('scale-dv', m_scale), ('node-clamp', m_node), ('fetlim', m_fetlim), ('A7-MOS', m_a7), ('gmin-step', m_gmin), ('src-step', m_src), ('ptran', m_ptran), ('arclength', m_arc), ('P-wave', m_wave), ('P-wave(2it)', m_wave2), ('P-wave(1it)', m_wave1)):
        c.cnt = dict(Ef=0, Ev=0); t1 = time.perf_counter()
        try: ok, x = f(c, vk)
        except Exception as ex: ok = False; x = Z(c)
        res = B.dc_resid(c, x, vk) if np.all(np.isfinite(x)) else np.inf; c.cnt['Ev'] -= c.M
        out.append('%s %s%.1f' % (lab, '' if (ok and res < 1e-9) else 'FAIL@', E(c)))
    L, big = m_wave.info
    print('%-9s M=%5d N=%5d levels=%4d maxSCC=%4d | ' % (name, c.M, c.N, L, big) + ' | '.join(out) + '  [%.1fs]' % (time.perf_counter() - t0))
