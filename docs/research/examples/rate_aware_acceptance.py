"""When may an iteration on a held factor stop?

Shows: with a fresh factor the last step bounds the error; with a held factor
the error shrinks by a constant rho a step, and the same test stops too early.
Multiplying the last step by rho / (1 - rho), with rho taken from the last two
steps, restores the bound with no new constant. The core's shared-factor mode
(DECISIONS RM8) uses the plain test today; first-order replay holds slopes too.
Topic: docs/research/verdicts/12c-newton-start-and-sweep-decisions.md (R1-A4r)
Source: round 1, A4 (experiments/e1_noise_mc.py), cut down to one diode.
Run: python3 -I rate_aware_acceptance.py
"""
import math

IS, VT, R, TOL = 1e-14, 0.02585, 1e3, 1e-6


def residual(v, source):
    return (v - source) / R + IS * (math.exp(v / VT) - 1)


def slope(v):
    return 1 / R + IS / VT * math.exp(v / VT)


def solve(source, start, held=None, rate_aware=False, tolerance=TOL):
    """The accepted voltage and the iterations. `held` freezes the slope."""
    v, before = start, None
    for iteration in range(1, 200):
        step = -residual(v, source) / (held or slope(v))
        v += step
        bound = abs(step)
        if rate_aware:
            if before is None or abs(step) >= before:
                bound = math.inf
            else:
                rho = abs(step) / before
                bound = abs(step) * rho / (1 - rho)
        if iteration > 1 and bound <= tolerance:
            return v, iteration
        before = abs(step)
    raise SystemExit("no convergence")


def main():
    nominal, _ = solve(1.0, 0.6, tolerance=1e-14)
    held = slope(nominal)
    worst = {"fresh": 0.0, "held, plain": 0.0, "held, rate": 0.0}
    count = dict.fromkeys(worst, 0)
    samples = [1.0 + 0.30 * k / 20 for k in range(-20, 21) if k]
    for source in samples:  # supplies either side of the nominal point
        truth, _ = solve(source, nominal, tolerance=1e-14)
        for name, options in (("fresh", {}), ("held, plain", {"held": held}),
                              ("held, rate", {"held": held, "rate_aware": True})):
            v, iterations = solve(source, nominal, **options)
            worst[name] = max(worst[name], abs(v - truth))
            count[name] += iterations
    assert worst["fresh"] < 1e-3 * TOL
    assert worst["held, plain"] > TOL            # accepted outside its own tolerance
    assert worst["held, rate"] <= 1.5 * TOL      # back inside, up to rho's own drift
    for name in worst:
        print(f"{name:12s} worst error {worst[name] / TOL:9.2e} tolerances, {count[name] / len(samples):.1f} iterations")


main()
