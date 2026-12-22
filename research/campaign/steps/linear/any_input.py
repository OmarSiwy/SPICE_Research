#!/usr/bin/env python3
"""When the input is no line between corners: a sine and a decaying ring into the RC line, as many corners as it takes.

    python3 -I any_input.py

A solve of one_shot.py belongs to a source and a pole, never to a corner, so an input is first replaced by lines and only
the scalar weights grow. The line of 200 segments is driven by v(t); truth is the trapezoid at 0.1 ps (halving it moves
the answer by under 1e-7 V, printed). Lines of length d miss v by up to v'' d^2 / 8.
"""
import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as spl
import importlib.util, os, sys
sys.dont_write_bytecode = True
source = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "one_shot.py")).read()
FITTED = eval(source[source.index("FITTED = ") + 9:source.index("}\n", source.index("FITTED = ")) + 1])

N, END = 200, 2e-9
g = np.full(N + 1, 1 / 20.0); g[0] = 1 / 100.0           # from the source, then segment by segment
G = sp.diags([np.append(g[:-1] + g[1:], g[-1]), -g[1:], -g[1:]], [0, 1, -1]).tocsc()
C = sp.diags(np.append(1e-17, np.full(N, .5e-15))).tocsc()
b = np.zeros(N + 1); b[0] = g[0]
inputs = {"sine 1 GHz": lambda t: .6 * np.sin(2 * np.pi * 1e9 * t), "sine 10 GHz": lambda t: .6 * np.sin(2 * np.pi * 1e10 * t),
          "ring 20 GHz, 50 ps": lambda t: np.exp(-t / 50e-12) * np.sin(2 * np.pi * 2e10 * t)}
times = np.linspace(10e-12, END, 200)


def trapezoid(v, h):
    n = round(END / h)
    lu = spl.splu((2 / h * C + G).tocsc())
    x = np.zeros(N + 1)
    keep, every = [], round(10e-12 / h)
    f = b * v(0.0) - G @ x
    for k in range(1, n + 1):
        x1 = lu.solve(2 / h * (C @ x) + f + b * v(k * h))
        f = b * v(k * h) - G @ x1
        x = x1
        if k % every == 0:
            keep.append(x)
    return np.array(keep)


def one_shot(v, corners):
    t = np.linspace(0, END, corners + 1)
    slope = np.diff(v(t)) / np.diff(t)
    change = np.diff(np.concatenate([[0], slope]))
    x, top, solves = np.zeros((len(times), N + 1)), END * 1.0000001, 0
    for points in (12, 12, 10, 8, 6):
        lag = times[:, None] - t[None, :-1]
        here = (lag > top / 10) & (lag <= top)
        if here.any():
            angle, step, scale = FITTED[points][1:]
            u = (np.arange(points) + .5) * step
            for z, w in zip(scale / top * (1 + np.sin(1j * u - angle)), step / np.pi * 1j * scale / top * np.cos(1j * u - angle)):
                weight = (np.where(here, np.exp(z * np.where(here, lag, 0)), 0) * change).sum(1)
                x += np.imag(np.outer(weight * w / z ** 2, spl.splu((G + z * C).tocsc()).solve(b.astype(complex))))
                solves += 1
        top /= 10
    return x, solves


for name, v in inputs.items():
    truth, half = trapezoid(v, 1e-13), trapezoid(v, 2e-13)
    print(f"{name}: the truth moves by {np.abs(truth - half).max():.1e} V between 0.2 and 0.1 ps")
    for corners in (50, 200, 1000, 4000):
        x, solves = one_shot(v, corners)
        print(f"  {corners:5d} corners, {solves} complex solves: worst error {np.abs(x - truth).max():.1e} V")
