"""Known node voltages leave the matrix: an ideal grounded source removes its node and its branch current. The voltages
Newton takes are the MNA system's to rounding, on fewer unknowns with no zero pivot. The source's current must still be
tested, as ngspice does, or the loop stops early (571 iterations instead of 589 on tran_chain_100).
Topic: 02-formulations.md. Source: r5 small section 4, S2 and S3. Command: python3 -I source_elimination.py"""
import numpy as np
UT, VDD, N = 0.0259, 1.0, 12

def F(x):
    s = np.logaddexp(0, x / 2); return s * s, s / (1 + np.exp(-x / 2))
def mos(vg, vd, k=2e-6, n=1.3):
    p = (vg - 0.3) / n; a, da = F(p / UT); b, db = F((p - vd) / UT)
    return k * (a - b), k * (da - db) / (n * UT), k * db / UT

def stamps(vin, v, up):
    """per stage: PMOS and NMOS currents and their partials by input, output and supply"""
    i1, g1, d1 = mos(vin, v); i2, g2, d2 = mos(up - vin, up - v)
    return i1, i2, g1, d1, g2, d2

def full(x, vin, load=1e-5):
    """MNA: supply node, input node, N outputs, then the two source currents"""
    up, inp, v, iv, ii = x[0], x[1], x[2:2 + N], x[-2], x[-1]
    g = np.r_[inp, v[:-1]]; f, J = np.zeros(N + 4), np.zeros((N + 4, N + 4)); i1, i2, g1, d1, g2, d2 = stamps(g, v, up)
    o = np.arange(N) + 2; gate = np.r_[1, o[:-1]]
    f[o] = i1 - i2 + load * v; f[0] = i2.sum() + iv; f[1] = ii; f[-2] = up - VDD; f[-1] = inp - vin
    J[o, o] = d1 + d2 + load; J[o, gate] += g1 + g2; J[o, 0] = -(g2 + d2)
    J[0, 0] = (g2 + d2).sum(); np.add.at(J, (0, o), -d2); np.add.at(J, (0, gate), -g2)
    J[0, -2] = J[1, -1] = J[-2, 0] = J[-1, 1] = 1
    return f, J

def reduced(v, vin, load=1e-5):
    """only the outputs are unknowns; the supply current is a sum over the transistors on the rail, read, not solved"""
    g = np.r_[vin, v[:-1]]; i1, i2, g1, d1, g2, d2 = stamps(g, v, VDD); r = np.arange(N)
    J = np.diag(d1 + d2 + load); J[r[1:], r[:-1]] = (g1 + g2)[1:]
    dv_supply = lambda dv: -(i2.sum() - (d2 * dv).sum() - (g2[1:] * dv[:-1]).sum())   # the current and its first-order change
    return i1 - i2 + load * v, J, dv_supply

vin = 0.0; v = np.where(np.arange(N) % 2 == 0, 0.8, 0.2)
x = np.r_[VDD, vin, v, 0.0, 0.0]; f, J = full(x, vin)
print(f"MNA: {len(x)} unknowns, {np.count_nonzero(J)} entries, {np.sum(np.diag(J) == 0)} zero diagonals; "
      f"reduced: {N} unknowns, {np.count_nonzero(reduced(v, vin)[1])} entries, 0")
previous = None
for it in range(1, 40):
    f, J = full(x, vin); x = x + np.linalg.solve(J, -f)
    fr, Jr, supply = reduced(v, vin); dv = np.linalg.solve(Jr, -fr); current = supply(dv); v = v + dv
    assert np.abs(x[2:2 + N] - v).max() < 1e-10 and abs(x[-2] - current) < 1e-15 + 1e-9 * abs(current)
    voltages = np.abs(dv).max() <= 1e-3 * np.abs(v).max() + 1e-6
    supply_ok = previous is not None and abs(current - previous) <= 1e-3 * max(abs(current), abs(previous)) + 1e-12
    if voltages: print(f"iteration {it}: voltages settled, supply current {current:.4e} A {'settled' if supply_ok else 'still moving'}")
    if voltages and supply_ok: break
    previous = current
assert it < 39 and np.abs(full(x, vin)[0]).max() < 1e-9
