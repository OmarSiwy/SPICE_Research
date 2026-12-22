"""Shooting with the trapezoid is singular at even step counts: a mode far faster than the step, and the current of a
capacitor across a source, are multiplied by -1 a step, so M - I has an eigenvalue 0. Opening each period with one
step of TR-BDF2 forgets the fast part and keeps second order.
Topic: 05-other-analyses.md. Source: DECISIONS BA1; PLAN step 0. Command: python3 -I shooting_opening_step.py"""
import numpy as np
W = 2 * np.pi * 1e4; T = 1e-4
A = np.diag([-1 / 2e-5, -1 / 1e-17])                             # a slow RC and an RC of 1e-17 s, both driven
drive = lambda t: -np.diag(A) * np.sin(W * t)
G = 2 - np.sqrt(2)

def flow(x, S, steps, opening):
    """one period from x, with the sensitivity S of the state to the start"""
    h, I = T / steps, np.eye(2)
    for n in range(steps):
        t = n * h
        if n == 0 and opening:
            M = np.linalg.inv(I - G * h / 2 * A); a, b = 1 / (G * (2 - G)), (1 - G)**2 / (G * (2 - G))
            stage = lambda v, d0, d1: M @ (v + G * h / 2 * (A @ v + d0 + d1))
            xg = stage(x, drive(t), drive(t + G * h)); Sg = M @ (S + G * h / 2 * A @ S)
            x, S = M @ (a * xg - b * x + G * h / 2 * drive(t + h)), M @ (a * Sg - b * S)
        else:
            M = np.linalg.inv(I - h / 2 * A)
            x, S = M @ (x + h / 2 * (A @ x + drive(t) + drive(t + h))), M @ (S + h / 2 * A @ S)
    return x, S

exact = np.array([-(W * 2e-5) / (1 + (W * 2e-5)**2), -(W * 1e-17) / (1 + (W * 1e-17)**2)])
errors = {}
for steps in (100, 101, 200):
    for opening in (False, True):
        x0 = np.zeros(2); xT, M = flow(x0, np.eye(2), steps, opening)
        condition = np.linalg.cond(M - np.eye(2))
        if condition > 1e4: print(f"{steps} steps, plain trapezoid: singular, condition {condition:.0e}"); assert steps % 2 == 0 and not opening; continue
        start = x0 - np.linalg.solve(M - np.eye(2), xT - x0)      # the problem is linear: one shooting update
        errors[steps, opening] = abs(start[0] - exact[0])
        print(f"{steps} steps, {'opening TR-BDF2 step' if opening else 'plain trapezoid     '}: error {errors[steps, opening]:.2e} V, condition {condition:.1f}")
assert 3.5 < errors[100, True] / errors[200, True] < 4.5 and (100, False) not in errors
