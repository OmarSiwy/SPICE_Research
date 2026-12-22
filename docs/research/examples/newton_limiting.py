"""Newton from zero on the shared example: plain, and with SPICE's junction limiting (pnjlim).
The device is evaluated at the limited voltage; an iteration that was limited is never accepted.
Topic: 03-operating-point-and-newton.md. Source: collection A01 section 3 (18 iterations plain, 11 limited).
Command: python3 -I newton_limiting.py"""
import numpy as np
VT, VDD, IS, BF, RD, RE, RL, RS = 25.852e-3, 5.0, 1e-14, 100.0, 4e3, 1e3, 1e3, 10.0
K, VTH, LAM = 2e-3, 0.5, 0.05
VCRIT = VT * np.log(VT / (np.sqrt(2) * IS))

def mos(vg, vd):
    ov = vg - VTH
    if ov <= 0: return 0.0, 0.0
    m = 1 + LAM * vd
    if vd >= ov: return 0.5 * K * ov * ov * m, 0.5 * K * ov * ov * LAM
    core = K * (ov * vd - 0.5 * vd * vd)
    return core * m, K * (ov - vd) * m + core * LAM

def pnjlim(new, old):
    if new <= VCRIT or abs(new - old) <= 2 * VT: return new, False
    if old > 0:
        arg = 1 + (new - old) / VT
        return (old + VT * np.log(arg) if arg > 0 else VCRIT), True
    return VT * np.log(new / VT), True

def solve(limit, u=1.0):
    x, junction = np.zeros(3), 0.0
    for it in range(1, 200):
        vd, ve, vo = x
        vbe, limited = pnjlim(vd - ve, junction) if limit else (vd - ve, False)
        junction = vbe
        g = IS * np.exp(vbe / VT) / VT; i = IS * (np.exp(vbe / VT) - 1)
        i += g * ((vd - ve) - vbe)                           # the linearised junction, read at the iterate
        ID, gds = mos(u, vd)
        F = np.array([(vd - VDD) / RD + ID + i / BF, ve / RE - i * (1 + 1 / BF) + (ve - vo) / RS, (vo - ve) / RS + vo / RL])
        J = np.array([[1 / RD + gds + g / BF, -g / BF, 0], [-g * (1 + 1 / BF), 1 / RE + 1 / RS + g * (1 + 1 / BF), -1 / RS],
                      [0, -1 / RS, 1 / RS + 1 / RL]])
        dx = np.linalg.solve(J, -F); x = x + dx
        if not limited and np.abs(dx).max() < 1e-10: return x, it
    raise SystemExit("no convergence")

plain, n_plain = solve(False)
held, n_held = solve(True)
print(f"plain {n_plain} iterations, pnjlim {n_held}; v = {held}")
answer = np.array([3.592396546, 2.892613149, 2.863973415])
assert np.abs(plain - answer).max() < 1e-8 and np.abs(held - answer).max() < 1e-8
assert n_plain > n_held and n_held <= 13
