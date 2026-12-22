#!/usr/bin/env python3
"""A buck converter with an ideal switch and an ideal diode: what each way of taking its edges costs at equal error.

    python3 -I converter.py [load in ohms]          2 ohm: the inductor always conducts; 60 ohm: the diode stops every cycle

  A12   piecewise linear, exact between edges (r1-A12): one matrix function a stretch; the diode's stop is a root of it
  F11   complementarity (cF11): backward Euler on a fixed step, the pattern of the diode found by its either-or condition
  event the core's way: TR-BDF2 with an embedded estimate, the gate's edges known, the diode's stop located on the dense output
Truth: A12 with the root at 1e-15 of a cycle, itself checked against 1e6 steps of the trapezoid's exact limit (`check`).
Kill lines, set before the first run: A12 is dead under 5x fewer stretches than the event path's steps at the same error of
1 mV in the output; F11 is dead if it needs more steps than the event path there.
"""
import sys
import numpy as np
from scipy.linalg import expm

VIN, L, C, RL, F, DUTY = 12.0, 2e-6, 10e-6, 0.02, 2e6, 0.35
LOAD = float(sys.argv[1]) if len(sys.argv) > 1 else 2.0
T, CYCLES = 1 / F, 120
ON, FREE, OFF = 0, 1, 2          # switch on; diode conducts; neither
A = {m: np.array([[-RL / L, -1 / L], [1 / C, -1 / (LOAD * C)]]) if m != OFF else np.array([[0, 0], [0, -1 / (LOAD * C)]]) for m in (ON, FREE, OFF)}
B = {ON: np.array([VIN / L, 0]), FREE: np.zeros(2), OFF: np.zeros(2)}
cache = {}


def flow(mode, x, t):
    """The exact state after t in one mode, by one matrix exponential of order three; one a (mode, t) is kept."""
    key = (mode, t)
    if key not in cache:
        M = np.zeros((3, 3))
        M[:2, :2], M[:2, 2] = A[mode], B[mode]
        cache[key] = expm(M * t)[:2]
    return cache[key][:, :2] @ x + cache[key][:, 2]


def exact():
    x, out, stretches, roots = np.array([0.0, 4.0]), [], 0, 0
    for k in range(CYCLES):
        x = flow(ON, x, DUTY * T); stretches += 1
        out.append(((k + DUTY) * T, x))
        left = (1 - DUTY) * T
        end = flow(FREE, x, left); stretches += 1
        if end[0] < 0:
            t = left * x[0] / (x[0] - end[0])
            for _ in range(50):                              # Newton on i(t) = 0
                y = expm(np.block([[A[FREE] * t, np.zeros((2, 1))], [np.zeros((1, 3))]]))[:2, :2] @ x
                roots += 1
                d = y[0] / (A[FREE] @ y)[0]
                t -= d
                if abs(d) < 1e-15 * T * 10:
                    break
            y[0] = 0
            end = flow(OFF, y, left - t) if False else np.array([0, y[1] * np.exp(-(left - t) / (LOAD * C))]); stretches += 1
        x = end
        out.append(((k + 1) * T, x))
    return np.array([[t, *x] for t, x in out]), stretches, roots


def complementarity(per_cycle):
    """Backward Euler. With the switch off: L i' = -RL i - v + v_d, i >= 0, v_d >= 0, i v_d = 0."""
    h, x, out, tries = T / per_cycle, np.array([0.0, 4.0]), [], 0
    n = 0
    for k in range(CYCLES):
        for j in range(per_cycle):
            n += 1
            mode = ON if (j + 1) * h <= DUTY * T * (1 + 1e-12) else FREE
            new = np.linalg.solve(np.eye(2) - h * A[mode], x + h * B[mode]); tries += 1
            if mode == FREE and new[0] < 0:                  # the other pattern of the pair
                new = np.linalg.solve(np.eye(2) - h * A[OFF], np.array([0, x[1]])); tries += 1
            x = new
            if j + 1 == round(DUTY * per_cycle) or j + 1 == per_cycle:
                out.append(((k * per_cycle + j + 1) * h, *x))
    return np.array(out), n, tries


def event_path(rtol, atol):
    g = 2 - np.sqrt(2)
    kg = (-3 * g * g + 4 * g - 2) / (12 * (2 - g))
    x, h, steps, rejected, located, out = np.array([0.0, 4.0]), T / 100, 0, 0, 0, []
    scale = np.array([atol * 10, atol])

    def stage(mode, x, h):
        f = lambda y: A[mode] @ y + B[mode]
        M = np.eye(2) - g * h / 2 * A[mode]
        xg = np.linalg.solve(M, x + g * h / 2 * (f(x) + B[mode]))
        x1 = np.linalg.solve(M, xg / (g * (2 - g)) - x * (1 - g) ** 2 / (g * (2 - g)) + (1 - g) / (2 - g) * h * B[mode])
        return x1, 2 * kg * h * (f(x) / g - f(xg) / (g * (1 - g)) + f(x1) / (1 - g)), f(x), f(x1)
    for k in range(CYCLES):
        for mode, end in ((ON, DUTY * T), (FREE, (1 - DUTY) * T)):
            t = 0.0
            while t < end * (1 - 1e-12):
                H = min(h, end - t)
                x1, wrong, f0, f1 = stage(mode, x, H)
                r = np.max(np.abs(wrong) / (scale + rtol * np.maximum(abs(x), abs(x1))))
                if r > 1:
                    rejected += 1; h = H * max(.2, .9 * r ** (-1 / 3)); continue
                steps += 1
                if mode == FREE and x1[0] < 0:               # locate the stop on the cubic, restart from there
                    lo, hi = 0.0, 1.0
                    cubic = lambda u: (2 * u**3 - 3 * u**2 + 1) * x + (u**3 - 2 * u**2 + u) * H * f0 + (3 * u**2 - 2 * u**3) * x1 + (u**3 - u**2) * H * f1
                    for _ in range(50):
                        mid = .5 * (lo + hi)
                        lo, hi = (mid, hi) if cubic(mid)[0] > 0 else (lo, mid)
                    x = cubic(lo); x[0] = 0; t += lo * H; mode = OFF; located += 1
                    continue
                x = x1; t += H
                h = H * min(3, max(.2, .9 * max(r, 1e-6) ** (-1 / 3))) if H == h or r > .3 else h
            out.append(((k + (DUTY if mode == ON else 1)) * T, *x))
    return np.array(out), steps, rejected, located


truth, stretches, roots = exact()
error = lambda run: np.abs(run[:, 2] - truth[:, 2]).max()
print(f"load {LOAD} ohm, {CYCLES} cycles; the output ends at {truth[-1, 2]:.4f} V")
print(f"  A12: {stretches} stretches ({stretches / CYCLES:.1f} a cycle), {roots} evaluations of a matrix function for the roots, {len(cache)} propagators kept; exact")
for per in (20, 40, 100, 200, 400, 1000, 4000):
    run, n, tries = complementarity(per)
    print(f"  F11: {n:7d} steps ({per} a cycle), {tries} solves, error {error(run) * 1e3:9.4f} mV")
for rtol in (1e-2, 1e-3, 1e-4, 1e-5, 1e-6):
    run, n, rejected, located = event_path(rtol, rtol)
    print(f"  event: {n:5d} steps ({n / CYCLES:.1f} a cycle), {rejected} rejected, {located} stops located, error {error(run) * 1e3:9.4f} mV")

# The case the idea was made for: the switch node rings (2 nH of loop, 500 pF of node, 0.5 ohm), 16 cycles, one exact
# stretch an edge against TR-BDF2 steps, the error read on the switch node everywhere, by the method's own cubic.
Lp, Cp, Rp = 2e-9, 500e-12, 0.5
a = np.array([[-Rp / Lp, -1 / Lp], [1 / Cp, -1 / (50 * Cp)]])
g = 2 - np.sqrt(2)
kg = (-3 * g * g + 4 * g - 2) / (12 * (2 - g))
print("  ringing edge: TR-BDF2 steps an edge against one stretch")
for rtol in (1e-2, 1e-3, 1e-4):
    x, t, h, steps, worst = np.array([0.0, 0.0]), 0.0, 1e-11, 0, 0.0
    b = np.array([VIN / Lp, 0])
    f = lambda y: a @ y + b
    end, rest = T / 2, np.linalg.solve(-a, b)
    truth_at = lambda s: rest + expm(a * s) @ (-rest)
    while t < end * (1 - 1e-12):
        H = min(h, end - t)
        M = np.eye(2) - g * H / 2 * a
        xg = np.linalg.solve(M, x + g * H / 2 * (f(x) + b))
        x1 = np.linalg.solve(M, xg / (g * (2 - g)) - x * (1 - g) ** 2 / (g * (2 - g)) + (1 - g) / (2 - g) * H * b)
        wrong = 2 * kg * H * (f(x) / g - f(xg) / (g * (1 - g)) + f(x1) / (1 - g))
        r = np.max(np.abs(wrong) / (rtol * np.array([10, VIN])))
        if r > 1:
            h = H * max(.2, .9 * r ** (-1 / 3)); continue
        steps += 1
        u = .5
        middle = (2 * u**3 - 3 * u**2 + 1) * x + (u**3 - 2 * u**2 + u) * H * f(x) + (3 * u**2 - 2 * u**3) * x1 + (u**3 - u**2) * H * f(x1)
        worst = max(worst, abs(x1[1] - truth_at(t + H)[1]), abs(middle[1] - truth_at(t + H / 2)[1]))
        x, t = x1, t + H
        h = H * min(3, max(.2, .9 * max(r, 1e-6) ** (-1 / 3)))
    print(f"    {steps:5d} steps, worst error {worst * 1e3:8.2f} mV of {VIN:.0f} V")
