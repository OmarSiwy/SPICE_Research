"""Harmonic balance on time samples: R_n = f(x_n) + sum_m D_nm q(x_m) - b_n, D the spectral derivative. GMRES never forms
the matrix; the preconditioner is the period's mean G + j k w C, one small complex solve a harmonic. A diode-RC ladder.
Topic: 05-other-analyses.md. Sources: collection A07; r3 timescales 3.1 (P1); DECISIONS P4.
Command: python3 -I harmonic_balance_krylov.py"""
import numpy as np
N, K, W, R, C0 = 12, 16, 2 * np.pi * 1e6, 1e3, 1e-11
S = 2 * K + 1; n = np.arange(S); tau = 2 * np.pi * n / S
D = np.array([[0 if a == b else 0.5 * W * (-1.0)**(a - b) / np.sin(np.pi * (a - b) / S) for b in n] for a in n])
L = np.diag(np.full(N, 2 / R)) - np.diag(np.full(N - 1, 1 / R), 1) - np.diag(np.full(N - 1, 1 / R), -1); L[-1, -1] = 1 / R
k = np.fft.fftfreq(S, 1 / S)

def device(v):
    i = 1e-12 * (np.exp(np.minimum(v, 0.9) / 0.0259) - 1); return i, 1e-12 * np.exp(np.minimum(v, 0.9) / 0.0259) / 0.0259

def gmres(apply, b, tol, most=390):
    V, H, beta = [b / np.linalg.norm(b)], np.zeros((most + 1, most)), np.linalg.norm(b)
    for j in range(most):
        w = apply(V[j])
        for _ in range(2):
            for i in range(j + 1): h = V[i] @ w; H[i, j] += h; w = w - h * V[i]
        H[j + 1, j] = np.linalg.norm(w)
        e = np.zeros(j + 2); e[0] = beta
        y, *_ = np.linalg.lstsq(H[:j + 2, :j + 1], e, rcond=None)
        if np.linalg.norm(H[:j + 2, :j + 1] @ y - e) < tol * beta or H[j + 1, j] == 0: return np.array(V).T @ y, j + 1
        V.append(w / H[j + 1, j])
    raise SystemExit("GMRES stagnated")

def balance(amplitude, X, precondition=True):
    """Newton on the samples; returns them and the Krylov iterations of every step"""
    drive = np.zeros((S, N)); drive[:, 0] = amplitude * np.cos(tau) / R; counts = []
    for _ in range(60):
        i, g = device(X)
        residual = X @ L.T + i - drive + D @ (C0 * X)
        blocks = np.linalg.inv(L + np.diag(g.mean(axis=0)) + 1j * (k * W * C0)[:, None, None] * np.eye(N))
        jacobian = lambda V: V @ L.T + g * V + D @ (C0 * V)
        mean = lambda V: np.fft.ifft(np.einsum("kij,kj->ki", blocks, np.fft.fft(V, axis=0)), axis=0).real
        side = mean if precondition else (lambda V: V * R / 2)
        y, count = gmres(lambda v: jacobian(side(v.reshape(S, N))).ravel(), -residual.ravel(), 1e-8)
        dx = side(y.reshape(S, N)); counts.append(count); X = X + dx * min(1.0, 0.2 / np.abs(dx).max())
        if np.abs(dx).max() < 1e-10: return X, counts
    raise SystemExit("Newton did not settle")

X = np.zeros((S, N))
for amplitude in (0.3, 0.6, 1.0): X, counts = balance(amplitude, X)
_, plain = balance(1.0, X + 1e-6, precondition=False)          # the same last steps without the preconditioner
print(f"{S * N} unknowns, no matrix formed: GMRES iterations a Newton step {counts}; without the preconditioner {plain}")
assert np.median(counts) <= 25 and min(plain) > 4 * max(counts[-1:])

x, h, period = np.zeros(N), 1e-6 / 400, []                    # the oracle: a transient run to rest
rate = lambda v, t: np.r_[np.cos(W * t) / R, np.zeros(N - 1)] - L @ v - device(v)[0]
for step in range(400 * 20):
    t = (step + 1) * h; y, old = x.copy(), rate(x, step * h)
    for _ in range(20):
        d = np.linalg.solve(2 * C0 / h * np.eye(N) + L + np.diag(device(y)[1]), -(2 * C0 / h * (y - x)) + old + rate(y, t)); y = y + d
        if np.abs(d).max() < 1e-12: break
    x = y
    if step >= 400 * 19: period.append(x)
samples = np.fft.fft(np.array(period)[:, -1])[:4] / 400; ours = np.fft.fft(X[:, -1])[:4] / S
shift = np.exp(-1j * np.arange(4) * 2 * np.pi / 400)           # the stored period starts one step late
error = np.abs(samples * shift - ours).max()
print(f"first harmonics against {400 * 20} transient steps: {error:.1e} V")
assert error < 2e-5
