"""ngspice bounds the step on each DEVICE's charge and current, not on a node's sum. A node with several capacitors:
the sum rejects steps ngspice takes and accepts steps ngspice rejects (errors cancel).
Topic: 04-transient-and-time.md. Sources: DECISIONS SC1 to SC3; research/vs-ngspice section 8 (1,254 of 1,260 bounds wrong).
Command: python3 -I step_control_device_charges.py"""
import numpy as np
TRTOL, RELTOL, CHGTOL, ABSTOL = 7.0, 1e-3, 1e-14, 1e-12
FACTOR = {1: 0.5, 2: 0.08333333333}                          # cktterr.c, the trapezoid's constants by order

def bound(q, i, h, order):
    """CKTterr for one charge: q[0] is the new point, q[k] the point k back; i the currents now and one back"""
    tol = max(ABSTOL + RELTOL * max(abs(i[0]), abs(i[1])), RELTOL * max(abs(q[0]), abs(q[1]), CHGTOL) / h[0])
    d = list(q[:order + 2])                                  # the (order + 1)-th divided difference, uneven steps
    for level in range(order + 1):
        d = [(d[k] - d[k + 1]) / sum(h[k:k + level + 1]) for k in range(len(d) - 1)]
    limit = TRTOL * tol / max(ABSTOL, FACTOR[order] * abs(d[0]))
    return limit if order == 1 else limit ** 0.5

def verdicts(charges, currents, h, order):
    """charges[device][time]; the smallest bound of the devices, and the bound of the node's summed charge"""
    each = min(bound(q, i, h, order) for q, i in zip(charges, currents))
    return each / h[0], bound(np.sum(charges, axis=0), np.sum(currents, axis=0), h, order) / h[0]

h = np.full(3, 1e-12); back = np.arange(4)
curve = lambda bend: 1e-15 * (1 + bend * back ** 2)           # a charge near 1 fC with a chosen second difference
# Ten devices share a node. Each carries 40 uA, half one way and half the other, so the sum's current tolerance is nil
# while the errors of the ten add up. A step stands where its bound exceeds 0.9 of it.
q = np.array([curve(0.1)] * 10); i = np.array([[s * 4e-5] * 2 for s in [1, -1] * 5])
each, row = verdicts(q, i, h, 1)
print(f"errors add up: smallest device bound {each:6.2f} steps, row sum's {row:6.2f}")
assert each > 0.9 > row                                      # ngspice accepts, the row sum rejects
# Two devices whose curvatures cancel on the node.
q = np.array([curve(0.3), curve(-0.3)]); i = np.full((2, 2), 1e-6)
each, row = verdicts(q, i, h, 1)
print(f"errors cancel: smallest device bound {each:6.2f} steps, row sum's {row:9.2f}")
assert each < 0.9 < row                                      # ngspice rejects, the row sum accepts
# A cubic charge has a zero fourth and a constant third difference: the order-2 bound is a square root of it.
cubic = 1e-15 * (3.0 - back) ** 3
assert abs(bound(cubic, [0, 0], h, 2) - (7 * 1e-3 * 27e-15 / 1e-12 / (FACTOR[2] * 1e-15 * 1e36)) ** 0.5) < 1e-24
