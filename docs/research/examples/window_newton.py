"""Newton over a window of W time steps: devices of all W steps are evaluated together, then one forward sweep of W
linear solves couples the steps exactly (the Jacobian in time is block bidiagonal). Steps that pass SPICE's test retire
from the front; extrapolated ones join at the back. W = 1 is ordinary SPICE Newton. A round is one parallel
evaluation. TOY: smooth model, fixed steps, no limiting. Never tested on real circuits, study running (r5/window).
Topic: 04-transient-and-time.md. Source: r5/window/window.py. Command: python3 -I window_newton.py"""
import numpy as np
UT, VDD = 0.0259, 1.0

def F(x):
    s = np.logaddexp(0, x / 2); return s * s, s / (1 + np.exp(-x / 2))
def mos(vg, vd, k=7e-7, vt=0.3, n=1.3):
    p = (vg - vt) / n; a, da = F(p / UT); b, db = F((p - vd) / UT)
    return k * (a - b), k * (da - db) / (n * UT), k * db / UT

def pulse(t, delay=2e-11, rise=1e-11, width=1.5e-10):
    p = t - delay
    return 0.0 if p < 0 else min(1.0, p / rise) if p < rise + width else max(0.0, 1 - (p - rise - width) / rise)

def devices(x, t, ring):
    """a chain or a ring of inverters: current out of every node, and its Jacobian"""
    n = len(x); g = np.r_[x[-1] if ring else pulse(t), x[:-1]]
    i1, g1, d1 = mos(g, x); i2, g2, d2 = mos(VDD - g, VDD - x)
    J = np.diag(d1 + d2); J[np.arange(1, n), np.arange(n - 1)] += (g1 + g2)[1:]
    if ring: J[0, -1] += g1[0] + g2[0]
    return i1 - i2, J

def run(x0, ring, h, steps, W):
    n = len(x0); G = np.eye(n) * 1.3e-15 / h
    last, older, I_last = x0, x0, devices(x0, 0.0, ring)[0]
    window, wave, done, rounds, evaluations = [], [x0], 0, 0, 0
    while done < steps:
        while len(window) < min(W, steps - done):                     # a new step joins at the back, extrapolated
            tail = ([older, last] + window)[-2:]
            window.append(np.clip(2 * tail[1] - tail[0], -0.2, VDD + 0.2))
        found = [devices(x, (done + k + 1) * h, ring) for k, x in enumerate(window)]        # independent of each other
        rounds += 1; evaluations += len(window)
        dx, moves = np.zeros(n), []
        for k, x in enumerate(window):                               # the only sequential part: one solve a step
            back, I_back, J_back = (last, I_last, 0 * G) if k == 0 else (window[k - 1], *found[k - 1])
            r = G @ (x - back) + 0.5 * (found[k][0] + I_back)
            dx = np.clip(np.linalg.solve(G + 0.5 * found[k][1], -r + G @ dx - 0.5 * J_back @ dx), -0.3, 0.3)
            moves.append(dx)
        new = [x + d for x, d in zip(window, moves)]
        ready = 0
        while ready < len(new) and np.all(np.abs(moves[ready]) <= 1e-3 * np.maximum(np.abs(new[ready]), np.abs(window[ready])) + 1e-6):
            ready += 1                                                # a step retires only behind retired ones
        for x in new[:ready]: older, last = last, x; wave.append(x)
        if ready: I_last = devices(last, (done + ready) * h, ring)[0]
        done += ready; window = new[ready:]
        assert rounds < 50 * steps
    return rounds, evaluations, np.array(wave)

high = np.where(np.arange(30) % 2 == 0, VDD, 0.0)
for name, ring, x0, h in (("chain, 30 stages", False, high, 1e-12), ("ring, 11 stages", True, np.where(np.arange(11) % 2 == 0, 0.9, 0.1), 5e-13)):
    base = run(x0, ring, h, 200, 1)
    for W in (1, 4, 8, 16):
        rounds, evaluations, wave = run(x0, ring, h, 200, W)
        gain, price, worst = base[0] / rounds, evaluations / base[1], np.abs(wave - base[2]).max()
        print(f"{name:17s} W = {W:2d}: {rounds:4d} rounds ({gain:5.2f}x fewer), {price:4.2f}x the evaluations, worst change {worst:.0e} V")
        assert worst < 1e-5 and (W < 8 or gain > 3) and price < 2.5
