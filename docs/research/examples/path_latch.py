"""Shows: why BSIM4 needs no evaluation when a step is accepted. Its charge is a path sum,
q = pq + r (A(v) - pb), and an accepted point commits pq += r (A(v) - pb), pb = A(v). The sum telescopes, so the
committed latches cancel and q = r A(v) up to rounding, whatever the history. A latch whose coefficient moves
with bias does not cancel, so the property is tested per model, not assumed.
Topic: ../10-device-evaluation.md
Source: r5/audit-loops section 1 and F2; r5/small section 2, item 2; r4/models section 4.6
Run: python3 path_latch.py
"""
import math
import random

r, rng = 1.3e-15, random.Random(1)
charge = lambda v: math.log1p(math.exp(8 * v)) + 0.1 * v * v
worst = moving = equal_bytes = 0.0
for _ in range(2000):
    states = [[0.0, 0.0], [0.0, 0.0]]
    bent = 0.0
    before = 0.0
    for state in states:
        for _ in range(rng.randrange(1, 200)):  # two instances, two histories
            a = charge(rng.uniform(-1, 1.8))
            state[0], state[1] = state[0] + r * (a - state[1]), a
    v = rng.uniform(-1, 1.8)
    q = [pq + r * (charge(v) - pb) for pq, pb in states]
    worst = max(worst, *(abs(x - r * charge(v)) for x in q))
    equal_bytes += q[0] == q[1]
    for u in (rng.uniform(-1, 1.8), v):  # the same sum with r(v): the path matters
        bent, before = bent + r * (1 + u) * (charge(u) - before), charge(u)
    moving = max(moving, abs(bent - r * (1 + v) * charge(v)))
print(f"constant coefficient: worst {worst:.1e} C off the direct charge; two histories bit-equal in {equal_bytes / 20:.0f}% of pairs")
print(f"coefficient that moves with bias: {moving:.1e} C off, so that model still needs its commit")
assert worst < 1e-27 and moving > 1e-17
assert equal_bytes < 2000  # why a bit-equal key over the whole instance record misses
