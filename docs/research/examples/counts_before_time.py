"""Compare two simulators by counts and against the truth, before any clock.

Shows: a trapezoid with a truncation test stands for ngspice at default
tolerances; a copy with one extra evaluation a step takes the same grid and
the same waveform, so only the evaluation count betrays it; and agreement
with the default run says nothing about the error, which a run at tight
tolerances or the exact answer gives.
Topic: docs/research/13-against-ngspice.md
Source: research/vs-ngspice/compare.py and reference.py; r4 oracle section 5.
Run: python3 -I counts_before_time.py
"""
import math

TAU, END = 1.0, 5.0


def exact(t):
    """An RC charged by a sine: v' = (sin(3 t) - v) / tau, v(0) = 0."""
    w = 3.0
    d = 1 + w * w
    return (math.sin(w * t) - w * math.cos(w * t) + w * math.exp(-t / TAU)) / d


def run(reltol, extra_evaluation=False):
    slope = lambda t, v: (math.sin(3 * t) - v) / TAU
    t, v, h = 0.0, 0.0, 1e-3
    points, rejected, evaluations = [(t, v)], 0, 0
    while t < END - 1e-12:
        h = min(h, END - t)
        new = (v + h / 2 * (slope(t, v) + math.sin(3 * (t + h)) / TAU)) / (1 + h / (2 * TAU))
        evaluations += 2  # Newton: one step and one confirmation
        # Third derivative by differences of the slope, ngspice's shape of test.
        a, m, b = slope(t, v), slope(t + h / 2, (v + new) / 2), slope(t + h, new)
        error = abs(a - 2 * m + b) * 4 * h / 12
        bound = h * (7 * (reltol * max(abs(v), abs(new)) + 1e-6) / max(error, 1e-300)) ** (1 / 3)
        if bound < 0.9 * h:
            rejected, h = rejected + 1, bound
            continue
        t, v = t + h, new
        evaluations += extra_evaluation
        points.append((t, v))
        h = min(bound, 2 * h)
    return points, rejected, evaluations


def main():
    reference, r_a, n_a = run(1e-3)
    ours, r_b, n_b = run(1e-3, extra_evaluation=True)
    tight, _, _ = run(1e-6)

    assert ours == reference and r_a == r_b          # same grid, same bits
    steps = len(reference) - 1
    assert n_b - n_a == steps                        # the cost shows only here

    error = max(abs(v - exact(t)) for t, v in reference)
    fine = max(abs(v - exact(t)) for t, v in tight)
    apart = max(abs(a[1] - b[1]) for a, b in zip(reference, ours))
    assert apart == 0 and error > 10 * fine > 0
    print(f"{steps} steps, {r_a} rejected; evaluations {n_a} against {n_b} (+{100 * (n_b - n_a) // n_a}%); "
          f"apart {apart:.0e} V, from the truth {error:.1e} V, tight run {fine:.1e} V")


main()
