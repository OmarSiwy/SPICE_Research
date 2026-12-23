"""Shared example (00-shared-example.md) re-implemented, batched over lanes.
x = [vd, ve, vo, iL]; all functions accept x of shape (M,4) and parameter arrays of shape (M,) or scalars.
"""
import numpy as np

VT = 25.852e-3
VDD = 5.0
KB = 1.380649e-23
QE = 1.602176634e-19
TEMP = 300.0

P0 = dict(RD=4e3, RE=1e3, RL=1e3, Rs=10.0, L=1e-3, C0=100e-9, a=0.1,
          k=2e-3, vth=0.5, lam=0.05, gamma=0.667, IS=1e-14, bf=100.0, br=2.0)


def mos(u, vd, p):
    vov = u - p['vth']
    vds = vd
    k, lam = p['k'], p['lam']
    sat = vds >= vov
    core_t = k * (vov * vds - 0.5 * vds * vds)
    ID = np.where(sat, 0.5 * k * vov * vov * (1 + lam * vds), core_t * (1 + lam * vds))
    gm = np.where(sat, k * vov * (1 + lam * vds), k * vds * (1 + lam * vds))
    gds = np.where(sat, 0.5 * k * vov * vov * lam, k * (vov - vds) * (1 + lam * vds) + core_t * lam)
    off = vov <= 0
    return np.where(off, 0.0, ID), np.where(off, 0.0, gm), np.where(off, 0.0, gds)


def evaluate(x, u, p):
    """returns f (M,4), q (M,4), G (M,4,4), C (M,4,4), aux dict"""
    x = np.atleast_2d(x)
    vd, ve, vo, iL = x[:, 0], x[:, 1], x[:, 2], x[:, 3]
    ID, gm, gds = mos(u, vd, p)
    eF = np.exp((vd - ve) / VT)
    eR = np.exp((vd - VDD) / VT)
    IS, bf, br = p['IS'], p['bf'], p['br']
    IF = IS * (eF - 1)
    IR = IS * (eR - 1)
    gF = IS * eF / VT
    gR = IS * eR / VT
    IB = IF / bf + IR / br
    IE = IF * (1 + 1 / bf) - IR
    IC = IE - IB
    M = x.shape[0]
    f = np.empty((M, 4))
    f[:, 0] = (vd - VDD) / p['RD'] + ID + IB
    f[:, 1] = ve / p['RE'] - IE + iL
    f[:, 2] = -iL + vo / p['RL']
    f[:, 3] = -(ve - vo) + p['Rs'] * iL
    q = np.zeros((M, 4))
    q[:, 2] = p['C0'] * (vo + 0.5 * p['a'] * vo * vo)
    q[:, 3] = p['L'] * iL
    G = np.zeros((M, 4, 4))
    G[:, 0, 0] = 1 / p['RD'] + gds + gF / bf + gR / br
    G[:, 0, 1] = -gF / bf
    G[:, 1, 0] = -gF * (1 + 1 / bf) + gR
    G[:, 1, 1] = 1 / p['RE'] + gF * (1 + 1 / bf)
    G[:, 1, 3] = 1.0
    G[:, 2, 2] = 1 / p['RL']
    G[:, 2, 3] = -1.0
    G[:, 3, 1] = -1.0
    G[:, 3, 2] = 1.0
    G[:, 3, 3] = p['Rs']
    C = np.zeros((M, 4, 4))
    C[:, 2, 2] = p['C0'] * (1 + p['a'] * vo)
    C[:, 3, 3] = p['L']
    aux = dict(ID=ID, gm=gm, gds=gds, IC=IC, IB=IB, IE=IE, gF=gF, gR=gR)
    return f, q, G, C, aux


def dc_newton(u, p, x0=None, tol=1e-12, maxit=200, M=1):
    x = np.tile(np.array([3.6, 2.9, 2.86, 2.86e-3]), (M, 1)) if x0 is None else np.array(x0, dtype=float).reshape(-1, 4).copy()
    for it in range(maxit):
        f, q, G, C, aux = evaluate(x, u, p)
        dx = np.linalg.solve(G, -f[..., None])[..., 0]
        # simple junction-style damping on vbe change
        dvbe = dx[:, 0] - dx[:, 1]
        s = np.minimum(1.0, 0.1 / np.maximum(np.abs(dvbe), 1e-30))
        x = x + dx * s[:, None]
        if np.max(np.abs(dx)) < tol:
            break
    return x, it + 1


if __name__ == '__main__':
    x, it = dc_newton(1.0, P0)
    print('OP', x, 'iters', it)
    f, q, G, C, aux = evaluate(x, 1.0, P0)
    print('residual', f)
    print('G', G[0])
    print('C diag', np.diag(C[0]), {k: float(v[0]) for k, v in aux.items()})
