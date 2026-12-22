"""How the far steps of a window start decides whether Newton on it converges.

Shows   a sliding window of W time steps: all W linearised at once (a card's batch), coupled exactly by
        one forward sweep. Counts rounds and evaluations, with new steps started flat or on a line.
Topic   ../08-gpu.md, ../verdicts/08a-gpu-runtime-and-evaluation.md (WIN)
Source  written for this knowledge base; a second toy beside window_newton.py. Square-law inverters,
        fixed steps, dense blocks, SPICE's acceptance test. Counts, not times.
Run     python3 -I card_window_starts.py
"""
import numpy as np

N, VDD, VT, K, C, STEPS = 12, 1.2, 0.35, 4e-4, 2e-15, 480


def current(vg, vd):
    x = np.clip((vg - VT) / 0.03, -60, 60)
    ov, dov, t = 0.03 * np.logaddexp(0.0, x), 1.0 / (1.0 + np.exp(-x)), np.tanh(vd / 0.25)
    return K * ov * ov * t, 2 * K * ov * dov * t, K * ov * ov * (1 - t * t) / 0.25


def linearise(v, vin):
    vg = np.concatenate([vin[:, None], v[:, :-1]], axis=1)
    (n, ng, nd), (p, pg, pd) = current(vg, v), current(VDD - vg, VDD - v)
    J, i = np.zeros((len(v), N, N)), np.arange(N)
    J[:, i, i] = nd + pd + 1e-9
    J[:, i[1:], i[:-1]] = (ng + pg)[:, 1:]
    return n - p + 1e-9 * v, J


def run(W, h, line):
    """Waveform, rounds, evaluations a device; None when it does not converge."""
    t = np.arange(1, STEPS + 1) * h
    vin = VDD * 0.5 * (1 - np.cos(2 * np.pi * t / (120 * h)))
    x = np.tile(np.tile([VDD, 0.0], N // 2), (STEPS + 1, 1))
    done = end = rounds = evals = 0
    while done < STEPS:
        if rounds > 6 * STEPS:
            return None
        for n in range(end + 1, min(STEPS, done + W) + 1):
            slope = x[end] - x[end - 1] if line and end >= 2 else 0.0
            x[n] = x[n - 1] + slope
        end = min(STEPS, done + W)
        a, b = done + 1, end + 1
        f, J = linearise(x[a:b], vin[a - 1:b - 1])         # W steps, independent
        F = f + C / h * (x[a:b] - x[a - 1:b - 1])
        dx, worst = np.zeros(N), np.zeros(b - a)
        for n in range(b - a):                             # the chain that is left: one solve a step
            dx = np.clip(np.linalg.solve(J[n] + C / h * np.eye(N), C / h * dx - F[n]), -0.4, 0.4)
            x[a + n] += dx
            worst[n] = np.max(np.abs(dx) / (1e-3 * np.abs(x[a + n]) + 1e-6))
        rounds, evals = rounds + 1, evals + b - a
        done += b - a if (worst < 1).all() else int(np.argmin(worst < 1))
    return x[1:], rounds, evals


results = {}
for h in (2e-12, 5e-12):
    ref, r1, e1 = run(1, h, True)
    print(f"step {h * 1e12:.0f} ps: one step at a time, {r1} rounds")
    for W in (4, 16, 64):
        for line in (False, True):
            got = run(W, h, line)
            results[h, W, line] = got
            start = "line" if line else "flat"
            if got is None:
                print(f"   W {W:2d}, {start} start: does not converge")
                continue
            x, r, e = got
            print(f"   W {W:2d}, {start} start: {r1 / r:5.1f}x fewer rounds, {e / e1:4.2f}x the evaluations, "
                  f"worst change {np.abs(x - ref).max():.0e} V")
            assert np.abs(x - ref).max() < 2e-3
assert all(results[h, W, False] is not None for h in (2e-12, 5e-12) for W in (4, 16, 64))
assert results[5e-12, 4, True] is None, "a line over a window leaves the supply range"
print("PASS")
