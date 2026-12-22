#!/usr/bin/env python3
"""r4-D6: a phase macromodel on an oscillator made to break it, against the warped envelope (D5) and the full run.

The LC oscillator of round 4 with two changes: its amplitude follows the control (the negative conductance does), and its
frequency follows its amplitude (the capacitance grows with v^2). The amplitude settles in about Q / pi cycles, so a control
that moves faster than that leaves the static table wrong. Units: 1 GHz near the centre, time in ns.

  PM   frequency against control from nine periodic solutions, a cubic through them; then only the phase is integrated
  EW   two states at 13 samples of the warped axis, one local frequency, one phase condition; trapezoid in slow time
  full DOP853 at 1e-11: the reference; its phase is read at rising zeros of v

Known answers first: with the control still, all three must give the same frequency; EW's own step is halved to show its error.
Kill line, from the verdict: PM's phase error over ten times EW's.
"""
import numpy as np
from scipy.integrate import solve_ivp
from scipy.optimize import brentq

N = 13
L = 1 / (2 * np.pi)                                 # nH with nF: 1 GHz at C = L
C0, KAPPA, G0, B = L, .15, .01, .0533               # nF, 1/V^2, S, S/V^2: Q about 100, amplitude about 0.5 V


def charge(v, vc): return C0 / (1 + .4 * (vc - .6)) ** 2 * (v + KAPPA * v ** 3)
def capacitance(v, vc): return C0 / (1 + .4 * (vc - .6)) ** 2 * (1 + 3 * KAPPA * v ** 2)
def dcharge_dvc(v, vc): return -.8 * C0 / (1 + .4 * (vc - .6)) ** 3 * (v + KAPPA * v ** 3)
def current(v, vc): return -G0 * (1 + 1.5 * (vc - .6)) * v + B * v ** 3
def conductance(v, vc): return -G0 * (1 + 1.5 * (vc - .6)) + 3 * B * v ** 2


# Trigonometric differentiation on N samples of one turn.
j = np.arange(N)
D = np.array([[0 if a == b else .5 * (-1.) ** (a - b) / np.sin(np.pi * (a - b) / N) for b in j] for a in j])


def periodic(vc, guess):
    """v, i at the samples and the angular rate w; the phase is fixed by v[0] = 0."""
    x = guess.copy()
    for _ in range(40):
        v, i, w = x[:N], x[N:2 * N], x[-1]
        r = np.r_[w * D @ charge(v, vc) + i + current(v, vc), w * L * D @ i - v, v[0]]
        J = np.zeros((2 * N + 1, 2 * N + 1))
        J[:N, :N] = w * D * capacitance(v, vc) + np.diag(conductance(v, vc))
        J[:N, N:2 * N] = np.eye(N)
        J[:N, -1] = D @ charge(v, vc)
        J[N:2 * N, :N] = -np.eye(N)
        J[N:2 * N, N:2 * N] = w * L * D
        J[N:2 * N, -1] = L * D @ i
        J[-1, 0] = 1
        d = np.linalg.solve(J, r)
        x -= d
        if np.abs(d).max() < 1e-12:
            return x
    raise SystemExit("no periodic solution")


def start(vc):
    a = 2 * np.pi * j / N
    return periodic(vc, np.r_[.5 * np.sin(a), -.5 * np.cos(a), 2 * np.pi])


def envelope(control, end, h):
    x = start(control(0.))
    phase, t = 0., 0.
    q = lambda x, t: np.r_[charge(x[:N], control(t)), L * x[N:2 * N]]
    def f(x, t):
        v, i, w = x[:N], x[N:2 * N], x[-1]
        return np.r_[w * D @ charge(v, control(t)) + i + current(v, control(t)), w * L * D @ i - v]
    out = [(0., 0.)]
    while t < end - 1e-9:
        step, new, now = min(h, end - t), x.copy(), t + min(h, end - t)
        vc, known = control(now), -q(x, t) + .5 * step * f(x, t)
        for _ in range(30):
            v, i, w = new[:N], new[N:2 * N], new[-1]
            r = np.r_[q(new, now) + known + .5 * step * f(new, now), v[0]]
            J = np.zeros((2 * N + 1, 2 * N + 1))
            J[:N, :N] = np.diag(capacitance(v, vc)) + .5 * step * (w * D * capacitance(v, vc) + np.diag(conductance(v, vc)))
            J[:N, N:2 * N] = .5 * step * np.eye(N)
            J[:N, -1] = .5 * step * D @ charge(v, vc)
            J[N:2 * N, :N] = -.5 * step * np.eye(N)
            J[N:2 * N, N:2 * N] = L * np.eye(N) + .5 * step * w * L * D
            J[N:2 * N, -1] = .5 * step * L * D @ i
            J[-1, 0] = 1
            d = np.linalg.solve(J, r)
            new -= d
            if np.abs(d).max() < 1e-11:
                break
        phase += .5 * step * (x[-1] + new[-1])
        x, t = new, now
        out.append((t, phase / 2 / np.pi))
    return np.array(out)


def full(control, d_control, end):
    x = start(control(0.))
    def f(t, y):
        vc = control(t)
        return [(-y[1] - current(y[0], vc) - dcharge_dvc(y[0], vc) * d_control(t)) / capacitance(y[0], vc), y[0] / L]
    zero = lambda t, y: y[0]
    zero.direction = 1
    s = solve_ivp(f, (0, end), [0., x[N]], method="DOP853", rtol=1e-11, atol=1e-13, events=zero, max_step=.2)
    t = s.t_events[0]
    t = t[t > 1e-6]
    return t, np.arange(1, len(t) + 1)


def main():
    grid = np.linspace(.3, .9, 9)
    solutions = [start(vc) for vc in grid]
    rate = np.polynomial.Polynomial.fit(grid, [s[-1] / 2 / np.pi for s in solutions], 7)
    print("amplitude", " ".join(f"{s[:N].max():.3f}" for s in solutions[::4]), "V; frequency", " ".join(f"{s[-1] / 2 / np.pi:.4f}" for s in solutions[::4]), "GHz")
    end = 400.
    still = lambda t: .7
    t, n = full(still, lambda t: 0., 100.)
    print(f"still control: full {(n[-1] - n[0]) / (t[-1] - t[0]):.9f}, periodic solution {start(.7)[-1] / 2 / np.pi:.9f} GHz")
    print("control: 0.6 + 0.15 sin; phase error in cycles, worst over 400 cycles")
    for period in (2000., 400., 100., 40., 15.):
        w = 2 * np.pi / period
        control, slope = (lambda t: .6 + .15 * np.sin(w * t)), (lambda t: .15 * w * np.cos(w * t))
        t, n = full(control, slope, end)
        fine = np.linspace(0, end, 200001)
        f = rate(control(fine))
        pm = np.r_[0, np.cumsum(.5 * (f[1:] + f[:-1]) * np.diff(fine))]
        # The zero of v lies at the start of the warped axis: phase counts turns from there.
        e_pm = np.abs(np.interp(t, fine, pm) - n).max()
        steps = {}
        for h in (2 * period / 100, period / 100):
            w_e = envelope(control, end, h)
            from scipy.interpolate import CubicSpline
            steps[h] = np.abs(CubicSpline(*w_e.T)(t) - n).max(), len(w_e) - 1
        (h0, (a, _)), (h1, (b, count)) = steps.items()
        print(f"  a period of {period:6.0f} cycles: PM {e_pm:.2e}, EW {a:.2e} then {b:.2e} ({count} steps); PM over EW {e_pm / b:8.1f}x")


if __name__ == "__main__":
    main()
