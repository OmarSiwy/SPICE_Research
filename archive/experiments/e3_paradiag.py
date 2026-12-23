"""E3: ParaDiag (alpha-circulant, averaged-Jacobian) all-at-once backward Euler on the shared example.
Each iteration = one batched device evaluation over time samples + Nt independent complex shifted solves
(lambda_k*C/h + G) + two FFTs. Compare with sequential BE (Nt steps x Newton iterations).
Run: python3 -I e3_paradiag.py
"""
import sys
sys.path.insert(0, '/home/claude/work/experiments')
import numpy as np
from shared import *

x0, _ = dc_newton(1.0, P0); x0 = x0[0]
f0, q0, G0, C0m, aux0 = evaluate(x0[None, :], 1.0, P0); G0 = G0[0]; C0m = C0m[0]
bu = np.array([aux0['gm'][0], 0, 0, 0])

def ev_nl(X, u):
    f, q, G, C, _ = evaluate(X, u, P0); return f, q, G, C
def ev_lin(X, u):
    X = np.atleast_2d(X); u = np.broadcast_to(u, (X.shape[0],))
    f = (X - x0) @ G0.T + np.outer(u - 1.0, bu); q = X @ C0m.T
    return f, q, np.broadcast_to(G0, (X.shape[0], 4, 4)), np.broadcast_to(C0m, (X.shape[0], 4, 4))

def sequential(ev, uvals, h):
    x = x0.copy(); q = ev(x[None, :], 1.0)[1][0]; out = []; nit = 0
    for u in uvals:
        xn = x.copy()
        for it in range(60):
            f, qn, G, C = ev(xn[None, :], u)
            r = (qn[0] - q) / h + f[0]
            dx = np.linalg.solve(C[0] / h + G[0], -r)
            dv = abs(dx[0] - dx[1]); xn = xn + dx * min(1.0, 0.1 / max(dv, 1e-30)); nit += 1
            if np.max(np.abs(dx)) < 1e-12: break
        x = xn; q = ev(x[None, :], u)[1][0]; out.append(x.copy())
    return np.array(out), nit

def paradiag(ev, uvals, h, alpha, Xref, prec=np.complex128, maxit=60, tols=(1e-3, 1e-6, 1e-9), update_avg=True, damp_vbe=True):
    Nt = len(uvals); X = np.tile(x0, (Nt, 1)); q_init = ev(x0[None, :], 1.0)[1][0]
    gam = alpha ** (np.arange(Nt) / Nt); lam = 1 - alpha ** (1 / Nt) * np.exp(-2j * np.pi * np.arange(Nt) / Nt)
    hit = {t: None for t in tols}; errs = []; Gb = Cb = None
    for it in range(1, maxit + 1):
        f, q, G, C = ev(X, uvals)
        qprev = np.vstack([q_init, q[:-1]])
        R = (q - qprev) / h + f                                    # f64 residual, batched over time samples
        if Gb is None or update_avg: Gb = G.mean(axis=0); Cb = C.mean(axis=0)
        Rh = np.fft.fft(R * gam[:, None], axis=0).astype(prec)
        A = (lam[:, None, None] * Cb[None] / h + Gb[None]).astype(prec)   # Nt independent complex systems
        Yh = np.linalg.solve(A, Rh[..., None])[..., 0]
        dX = -(np.fft.ifft(Yh.astype(np.complex128), axis=0).real / gam[:, None])
        if damp_vbe:
            dv = np.max(np.abs(dX[:, 0] - dX[:, 1])); dX *= min(1.0, 0.2 / max(dv, 1e-30))
        X = X + dX
        e = np.max(np.abs(X - Xref)); errs.append(e)
        for t in tols:
            if hit[t] is None and e < t: hit[t] = it
        if e < min(tols) or not np.isfinite(e) or e > 1e6: break
    return hit, errs

def report(name, ev, uvals, h, alphas=(1e-1, 1e-2, 1e-3, 1e-4)):
    Xref, nit = sequential(ev, uvals, h); Nt = len(uvals)
    print(f'\n{name}: Nt={Nt}, h={h:.1e}; sequential BE: {Nt} steps, {nit} Newton its ({nit/Nt:.2f}/step)')
    for a in alphas:
        for prec, pl in ((np.complex128, 'c128'), (np.complex64, 'c64 ')):
            hit, errs = paradiag(ev, uvals, h, a, Xref, prec)
            tail = f'final err {errs[-1]:.1e} after {len(errs)} its'
            rate = (errs[-1] / errs[max(0, len(errs) - 4)]) ** (1 / min(3, len(errs) - 1)) if len(errs) > 3 and errs[-1] > 0 else float('nan')
            print(f'   alpha={a:.0e} precond {pl}: iterations to 1e-3/1e-6/1e-9 = {hit[1e-3]}/{hit[1e-6]}/{hit[1e-9]} ; {tail}; late rate {rate:.2g}')


from scipy.sparse.linalg import gmres, LinearOperator
def paradiag_nk(name, uvals, h, alpha=1e-2, forcing=1e-2, restart=80):
    """Newton outer on the all-at-once system (exact block-bidiagonal Jacobian-vector products), GMRES inner,
    ParaDiag averaged-Jacobian alpha-circulant preconditioner."""
    Xref, nit_seq = sequential(ev_nl, uvals, h); Nt = len(uvals)
    X = np.tile(x0, (Nt, 1)); q_init = ev_nl(x0[None, :], 1.0)[1][0]
    gam = alpha ** (np.arange(Nt) / Nt); lam = 1 - alpha ** (1 / Nt) * np.exp(-2j * np.pi * np.arange(Nt) / Nt)
    total = 0; log = []
    for newton in range(1, 41):
        f, q, G, C = ev_nl(X, uvals); R = (q - np.vstack([q_init, q[:-1]])) / h + f
        Ainv = np.linalg.inv(lam[:, None, None] * C.mean(0)[None] / h + G.mean(0)[None])
        def J(v):
            V = v.reshape(Nt, 4); CV = np.einsum('nij,nj->ni', C, V)
            return ((CV - np.vstack([np.zeros(4), CV[:-1]])) / h + np.einsum('nij,nj->ni', G, V)).ravel()
        def Pinv(r):
            Rh = np.fft.fft(r.reshape(Nt, 4) * gam[:, None], axis=0)
            return (np.fft.ifft(np.einsum('nij,nj->ni', Ainv, Rh), axis=0).real / gam[:, None]).ravel()
        cnt = [0]
        dx, info = gmres(LinearOperator((4 * Nt, 4 * Nt), matvec=J), -R.ravel(), M=LinearOperator((4 * Nt, 4 * Nt), matvec=Pinv),
                         rtol=forcing, atol=0.0, restart=restart, maxiter=3, callback=lambda _: cnt.__setitem__(0, cnt[0] + 1), callback_type='pr_norm')
        dX = dx.reshape(Nt, 4); dv = np.max(np.abs(dX[:, 0] - dX[:, 1])); X = X + dX * min(1.0, 0.2 / max(dv, 1e-30))
        total += cnt[0]; e = np.max(np.abs(X - Xref)); log.append((cnt[0], e))
        if e < 1e-6: break
    print(f'  Newton-GMRES ParaDiag [{name}] Nt={Nt}: {newton} Newton its, {total} preconditioner applications (batched passes) to err<1e-6 '
          f'(final {e:.1e}); sequential: {nit_seq} Newton its; GMRES its per Newton: {[c for c, _ in log]}')

print('\n--- Newton-Krylov variant on the cases where the plain iteration is slow or fails ---')
for Nt in (100, 400):
    t = 1e-6 * np.arange(1, Nt + 1)
    paradiag_nk('Tone A=0.2', 1.0 + 0.2 * np.sin(2 * np.pi * 1e4 * t), 1e-6)
    paradiag_nk('Tone A=0.1', 1.0 + 0.1 * np.sin(2 * np.pi * 1e4 * t), 1e-6)
t = 2e-6 * np.arange(1, 257); paradiag_nk('Step', 1.0 + 0.1 * np.minimum(t / 2e-6, 1.0), 2e-6)
