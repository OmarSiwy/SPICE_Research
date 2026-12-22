"""One transposed solve gives every sensitivity and every noise source's share; one backward sweep over a stored
transient gives the noise variance at one instant (A6), equal to the forward covariance recursion.
Topic: 05-other-analyses.md. Sources: collection A05; challengers A6 (2.8666 uV). Command: python3 -I adjoint_sensitivity_noise.py"""
import numpy as np
VT, VDD, IS, BF, KB, Q = 25.852e-3, 5.0, 1e-14, 100.0, 1.380649e-23, 1.602176634e-19
P = dict(RD=4e3, RE=1e3, RL=1e3, K=2e-3, VTH=0.5)

def devices(x, u, p=P):
    vd, ve, vo, il = x; ov = max(u - p["VTH"], 0.0); m = 1 + 0.05 * vd
    e = np.exp((vd - ve) / VT); i, g = IS * (e - 1), IS * e / VT
    if vd >= ov: ID, gm, gds = p["K"] / 2 * ov**2 * m, p["K"] * ov * m, p["K"] / 2 * ov**2 * 0.05
    else:
        core = p["K"] * (ov * vd - vd * vd / 2); ID, gm, gds = core * m, p["K"] * vd * m, p["K"] * (ov - vd) * m + core * 0.05
    f = np.array([(vd - VDD) / p["RD"] + ID + i / BF, ve / p["RE"] - i * (1 + 1 / BF) + il, -il + vo / p["RL"], -(ve - vo) + 10 * il])
    G = np.array([[1 / p["RD"] + gds + g / BF, -g / BF, 0, 0], [-g * (1 + 1 / BF), 1 / p["RE"] + g * (1 + 1 / BF), 0, 1],
                  [0, 0, 1 / p["RL"], -1], [0, -1, 1, 10]])
    q, C = np.array([0, 0, 1e-7 * (vo + 0.05 * vo**2), 1e-3 * il]), np.diag([0, 0, 1e-7 * (1 + 0.1 * vo), 1e-3])
    ic, ib = i, i / BF; kt = 4 * KB * 300
    S = np.array([kt / p["RD"], kt / p["RE"], kt / p["RL"], kt * 10, kt * 0.667 * gm, 2 * Q * abs(ic), 2 * Q * abs(ib)])
    return f, q, G, C, S

unit = np.eye(4); B = np.array([unit[0], unit[1], unit[2], unit[3], unit[0], unit[1], unit[0] - unit[1]]).T
out = unit[2]

def newton(x, u, weight, history, p=P):
    for _ in range(80):
        f, q, G, C, _ = devices(x, u, p); d = np.linalg.solve(weight * C + G, -(weight * q + history + f))
        d *= min(1.0, 0.1 / max(abs(d[0] - d[1]), 1e-30)); x = x + d
        if np.abs(d).max() < 1e-12: return x
    raise SystemExit("no convergence")

x0 = newton(np.array([3.6, 2.9, 2.86, 2.86e-3]), 1.0, 0.0, np.zeros(4))
_, _, G, C, S = devices(x0, 1.0)

# 1. Sensitivities: G^T lam = e_out once, then a dot product a parameter.
lam = np.linalg.solve(G.T, out)
by_adjoint = {"RD": -lam[0] * -(x0[0] - VDD) / P["RD"]**2, "VTH": -lam[0] * -1.179620e-3}
for name, value in by_adjoint.items():
    d = 1e-5 * P[name]; hi, lo = (newton(x0, 1.0, 0.0, np.zeros(4), {**P, name: P[name] + s * d})[2] for s in (1, -1))
    print(f"d vo / d {name}: adjoint {value:.6e}, finite difference {(hi - lo) / (2 * d):.6e}")
    assert abs(value - (hi - lo) / (2 * d)) < 1e-4 * abs(value)

# 2. Stationary noise at 1 kHz: one transposed complex solve a frequency.
y = np.linalg.solve((G + 2j * np.pi * 1e3 * C).T, out)
share = np.abs(B.T @ y)**2 * S
print(f"noise at 1 kHz {np.sqrt(share.sum()) * 1e9:.2f} nV/rtHz, base shot noise {share[6] / share.sum():.1%}")
assert abs(np.sqrt(share.sum()) - 20.745e-9) < 5e-12

# 3. Noise at one instant of a large tone: store G, C, S on the way forward, then sweep back.
h, steps, x, store = 5e-7, 600, x0, []
for n in range(steps + 1):
    if n: x = newton(x, 0.8 + 0.2 * np.cos(2 * np.pi * n * h / 1e-4), 1 / h, -devices(x, 0.0)[1] / h)
    store.append(devices(x, 0.8 + 0.2 * np.cos(2 * np.pi * n * h / 1e-4))[2:])
lam, variance = np.zeros(4), 0.0
for n in range(steps, 0, -1):
    G, C, S = store[n]
    rhs = out if n == steps else store[n][1].T @ lam / h
    lam = np.linalg.solve((C / h + G).T, rhs); variance += (((B.T @ lam)**2) * S / (2 * h)).sum()
cov = np.zeros((4, 4))                                        # the oracle: N^2 unknowns a step instead of N
for n in range(1, steps + 1):
    G, C, S = store[n]; inverse = np.linalg.inv(C / h + G); phi = inverse @ store[n - 1][1] / h
    cov = phi @ cov @ phi.T + inverse @ B @ np.diag(S / (2 * h)) @ B.T @ inverse.T
print(f"sampled noise: adjoint {np.sqrt(variance) * 1e6:.4f} uV, covariance recursion {np.sqrt(cov[2, 2]) * 1e6:.4f} uV")
assert abs(variance / cov[2, 2] - 1) < 1e-9 and abs(np.sqrt(variance) - 2.8666e-6) < 2e-10
