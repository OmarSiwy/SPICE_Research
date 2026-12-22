"""Why a device returns its charge q and the partials dq/dv, never a capacitance times dv: the charge form telescopes
to zero over a cycle, C(v) dv does not. Then one backward-Euler step in the form dq/dt + f = 0.
Topic: 02-formulations.md. Source: collection F03 sections 3 and 4 (8 nC from nowhere; v_o = 2.851391 V).
Command: python3 -I charge_conservation.py"""
import numpy as np
C0, A = 100e-9, 0.1
q = lambda v: C0 * (v + A / 2 * v * v)
c = lambda v: C0 * (1 + A * v)

for n in (20, 200):
    up = np.linspace(0, 4, n + 1); v = np.r_[up, up[-2::-1]]
    charge = np.sum(np.diff(q(v)))
    capacitance = np.sum(c(v[1:]) * np.diff(v))
    print(f"{2 * n} steps of a 0-4-0 V cycle: charge form {charge:.1e} C, capacitance form {capacitance * 1e9:.2f} nC of {q(4) * 1e9:.0f}")
    assert abs(charge) < 1e-20
    if n == 20: assert abs(capacitance - 8e-9) < 1e-15       # the collection's hand count

# One step of the shared circuit in charge form: unknowns v_d, v_e, v_o, i_L; Jacobian C/h + G.
VT, VDD, IS, BF = 25.852e-3, 5.0, 1e-14, 100.0
def devices(x, u):
    """what every device returns, and all any analysis needs: f, q, G = df/dx, C = dq/dx"""
    vd, ve, vo, il = x; ov = u - 0.5; e = np.exp((vd - ve) / VT); i, g = IS * (e - 1), IS * e / VT
    ID, gds = 1e-3 * ov**2 * (1 + 0.05 * vd), 1e-3 * ov**2 * 0.05
    f = np.array([(vd - VDD) / 4e3 + ID + i / BF, ve / 1e3 - i * (1 + 1 / BF) + il, -il + vo / 1e3, -(ve - vo) + 10 * il])
    G = np.array([[1 / 4e3 + gds + g / BF, -g / BF, 0, 0], [-g * (1 + 1 / BF), 1e-3 + g * (1 + 1 / BF), 0, 1],
                  [0, 0, 1e-3, -1], [0, -1, 1, 10]])
    return f, np.array([0, 0, q(vo), 1e-3 * il]), G, np.diag([0, 0, c(vo), 1e-3])

def newton(x, u, history, weight):
    """weight * q(x) + history + f(x, u) = 0: DC is weight 0, backward Euler is 1/h"""
    for _ in range(50):
        f, charge, G, C = devices(x, u)
        dx = np.linalg.solve(weight * C + G, -(weight * charge + history + f)); x = x + dx
        if np.abs(dx).max() < 1e-13: return x
    raise SystemExit("no convergence")

start = newton(np.array([3.5, 2.8, 2.8, 2.8e-3]), 1.0, np.zeros(4), 0.0)
h = 2e-6; after = newton(start, 1.1, -devices(start, 1.0)[1] / h, 1 / h)
print("operating point", start, "after one step", after)
assert np.abs(start - [3.592396546, 2.892613149, 2.863973415, 2.863973415e-3]).max() < 1e-8
assert np.abs(after - [3.154515, 2.461078, 2.851391, 2.042497e-3]).max() < 2e-6
