#!/usr/bin/env python3
"""All slow points of an envelope at once (r1-A11) against a march along them.

    python3 -I envelope_at_once.py

A 1 MHz carrier, amplitude modulated at 1 kHz, into a tuned saturating stage and a diode peak detector (3 states: the
tank's voltage and current, the detector's voltage). The slow axis holds the state at the start of a carrier cycle; between
two slow points T_j the change is the trapezoid of the cycle map's own change, x_{j+1} - x_j = m/2 (D_j + D_{j+1}),
D(x, T) = cycle(x, T) - x. Unit of work: one cycle integrated with its 3 by 3 sensitivity (120 RK4 steps, all alike).
  march     Newton on one slow point after another, from the line through the two before
  at once   Newton on P slow points together, the start of every one from the last point known; one exact sweep joins them
Reference: every one of the 2,000 carrier cycles integrated, in a row.
Kill line (from the ledger, set before the first run): dead if P = 16 together integrate over 3 times the march's cycles.
"""
import numpy as np

FC, FM = 1e6, 1e3
Q, W0 = 30.0, 2 * np.pi * FC
RD, CD, VT, IS = 2e4, 2e-9, 0.0259 * 1.5, 1e-9      # detector: 40 us against a 1 ms envelope


def f(t, x, T):
    """State x (3, k): derivatives; T is the slow time, held during one cycle."""
    v, i, d = x
    drive = (0.5 * (1 + 0.6 * np.sin(2 * np.pi * FM * T))) * np.sin(W0 * t)
    gm = np.tanh(3 * drive) / 3 * 1.6
    diode = IS * (np.exp(np.minimum((v - d) / VT, 30)) - 1)
    ct = 1e-9
    return np.array([W0 * (-i - v / Q + gm / Q * 1.5) - diode / ct * 0.02, W0 * v, (diode - d / RD) / CD])


cycles = 0


def cycle(x, T, n=120):
    """The state one carrier cycle later and its 3 by 3 sensitivity, by differences carried in the same integration."""
    global cycles
    cycles += 1
    e = 1e-6
    X = np.column_stack([x] + [x + e * np.eye(3)[k] for k in range(3)])
    h = 1 / FC / n
    for k in range(n):
        t = k * h
        a = f(t, X, T); b = f(t + h / 2, X + h / 2 * a, T); c = f(t + h / 2, X + h / 2 * b, T); d = f(t + h, X + h * c, T)
        X = X + h / 6 * (a + 2 * b + 2 * c + d)
    return X[:, 0], (X[:, 1:] - X[:, :1]) / e


END = 2000
x = np.zeros(3)
for _ in range(400):                                 # settle at T = 0
    x, _ = cycle(x, 0.0)
start = x.copy()
truth = [x]
for k in range(END):
    x, _ = cycle(x, (k + .5) / FC)
    truth.append(x)
truth = np.array(truth)
TOL = np.array([1e-5, 1e-5, 1e-5])


def slow(points):
    return np.linspace(0, END, points + 1)


def residual(xa, Da, xb, Db, m):
    return xb - xa - ((m - 1) / 2 * Da + (m + 1) / 2 * Db)


def march(points):
    global cycles
    cycles = 0
    T, xs, rounds = slow(points), [start], 0
    D, _ = cycle(start, .5 / FC)
    D = D - start
    for j in range(points):
        m = T[j + 1] - T[j]
        x = xs[-1] if j == 0 else 2 * xs[-1] - xs[-2]
        for _ in range(30):
            y, S = cycle(x, (T[j + 1] - .5) / FC)
            rounds += 1
            r = residual(xs[-1], D, x, y - x, m)
            dx = np.linalg.solve(np.eye(3) - (m + 1) / 2 * (S - np.eye(3)), -r)
            x = x + dx
            if np.all(np.abs(dx) < TOL):
                break
        D = (y - (x - dx)) + (S - np.eye(3)) @ dx
        xs.append(x)
    return np.array(xs), cycles, rounds


def together(points, P):
    global cycles
    cycles = 0
    T, xs, rounds = slow(points), [start], 0
    D, _ = cycle(start, .5 / FC)
    D = D - start
    j = 0
    while j < points:
        p = min(P, points - j)
        # The guess: along the carrier's own amplitude where nothing else is known, all points at the last one.
        guess = [xs[-1].copy() for _ in range(p)]
        for _ in range(40):
            maps = [cycle(guess[k], (T[j + k + 1] - .5) / FC) for k in range(p)]
            rounds += 1
            before, dbefore, Dbefore, Sbefore, worst = xs[-1], np.zeros(3), D, None, 0.0
            new = []
            for k in range(p):
                m = T[j + k + 1] - T[j + k]
                y, S = maps[k]
                Dk = y - guess[k]
                r = residual(before, Dbefore, guess[k], Dk, m)
                if Sbefore is not None:
                    r = r - dbefore - (m - 1) / 2 * (Sbefore - np.eye(3)) @ dbefore
                dx = np.linalg.solve(np.eye(3) - (m + 1) / 2 * (S - np.eye(3)), -r)
                worst = max(worst, np.max(np.abs(dx) / TOL))
                before, dbefore, Dbefore, Sbefore = guess[k], dx, Dk, S
                new.append(guess[k] + dx)
            last = Dbefore + (Sbefore - np.eye(3)) @ dbefore
            guess = new
            if worst < 1:
                break
        xs += guess
        D = last
        j += p
    return np.array(xs), cycles, rounds


print(f"every cycle: {END} cycles in a row; the detector moves between {truth[:, 2].min():.3f} and {truth[:, 2].max():.3f} V")
for points in (32, 64, 128):
    at = slow(points).round().astype(int)
    xs, c, r = march(points)
    print(f"  {points:4d} slow points: march {c} cycles, {r} in a row, worst error {np.abs(xs - truth[at])[:, 2].max() * 1e3:.2f} mV in the detector")
    for P in (4, 16, 32):
        ys, c1, r1 = together(points, P)
        print(f"       {P:3d} together: {c1} cycles ({c1 / c:.2f} of the march's), {r1} in a row ({r / r1:.1f}x fewer), {np.abs(ys - xs).max():.1e} from the march")
