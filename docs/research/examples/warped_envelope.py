"""The warped envelope (S4): an oscillator whose frequency drifts. dq/dt1 + w(t1) dq/dtau + f = 0 with the local
frequency w an unknown and one phase condition: harmonic balance on tau, BDF2 with large steps on t1. The same steps
with a fixed fast frequency lose the oscillation.
Topic: 05-other-analyses.md. Source: r3 timescales section 2 (127 Newton iterations against 6,281).
Command: python3 -I warped_envelope.py"""
import numpy as np
L, G3, GN, END = 1e-3, 1.3333e-3, -1e-4, 10e-3                   # a Van der Pol tank; its capacitor falls 40% over 4 ms
def capacitor(t):
    u = np.clip((t - 2e-3) / 4e-3, 0, 1); return 1e-7 * (1 - 0.4 * (3 * u * u - 2 * u**3))

def envelope(K, slow, warped):
    S = 2 * K + 1; n = np.arange(S); tau = 2 * np.pi * n / S
    D = np.array([[0 if a == b else 0.5 * (-1.0)**(a - b) / np.sin(np.pi * (a - b) / S) for b in n] for a in n])
    X = np.stack([0.3 * np.cos(tau), 0.3 * np.sin(tau) / (1e5 * L)], axis=1); w, past, count, out = 1e5, [], 0, []
    for m in range(slow + 1):
        h = END / slow; C = np.array([capacitor(m * h), L])
        a, held = (0, 0) if m == 0 else (1 / h, -past[-1] / h) if m == 1 else (1.5 / h, (-2 * past[-1] + 0.5 * past[-2]) / h)
        free = warped or m == 0
        for _ in range(60):
            q = X * C; v, i = X.T
            R = a * q + held + w * D @ q + np.stack([i + GN * v + G3 * v**3, -v], axis=1)
            J = w * np.kron(D, np.diag(C)) + a * np.kron(np.eye(S), np.diag(C))
            for s in range(S): J[2 * s:2 * s + 2, 2 * s:2 * s + 2] += [[GN + 3 * G3 * v[s]**2, 1], [-1, 0]]
            row = np.zeros(2 * S); row[::2] = np.sin(tau)         # the phase condition: no sine part in v
            if free: J = np.block([[J, (D @ q).reshape(-1, 1)], [row, np.zeros((1, 1))]])
            d = np.linalg.solve(J, -(np.r_[R.ravel(), row @ X.ravel()] if free else R.ravel())); count += 1
            X = X + d[:2 * S].reshape(S, 2); w += d[-1] if free else 0
            if np.abs(d[:2 * S]).max() < 1e-11: break
        past.append(X * C); out.append((m * h, w, abs(np.fft.fft(X[:, 0])[1]) * 2 / S))
    return np.array(out), count

def brute(per_cycle=200):
    """RK4 through every cycle: the amplitude at the end and the phase, in cycles"""
    h = 2 * np.pi * np.sqrt(L * 0.6e-7) / per_cycle; t, y, cycles, peak = 0.0, np.array([0.3, 0.0]), 0.0, 0.0
    def rate(t, y):
        d = 1e-9; c = capacitor(t); slope = (capacitor(t + d) - capacitor(t - d)) / (2 * d)
        return np.array([-(y[1] + (GN + slope) * y[0] + G3 * y[0]**3) / c, y[0] / L])
    steps = 0
    while t < END:
        k1 = rate(t, y); k2 = rate(t + h / 2, y + h / 2 * k1); k3 = rate(t + h / 2, y + h / 2 * k2); k4 = rate(t + h, y + h * k3)
        new = y + h / 6 * (k1 + 2 * k2 + 2 * k3 + k4)
        if y[1] < 0 <= new[1]: cycles += 1; last = t + h * -y[1] / (new[1] - y[1])
        if t > END - 1e-4: peak = max(peak, abs(new[0]))
        t, y, steps = t + h, new, steps + 1
    return cycles, last, peak, steps

warp, its = envelope(3, 40, True); fixed, _ = envelope(3, 40, False)
cycles, last, peak, steps = brute()
t = np.linspace(0, last, 20001); phase = np.trapezoid(np.interp(t, warp[:, 0], warp[:, 1]), t) / (2 * np.pi)
print(f"warped: 40 slow steps, {its} Newton iterations on 15 unknowns; {phase:.3f} cycles against {cycles:.0f}, "
      f"amplitude {warp[-1, 2]:.4f} against {peak:.4f} V; brute force {steps} steps")
print(f"unwarped, same steps: amplitude {fixed[-1, 2]:.1e} V")
assert its < 200 and abs(phase - cycles) < 0.05 and abs(warp[-1, 2] - peak) < 3e-3 and fixed[-1, 2] < 0.1 * peak
