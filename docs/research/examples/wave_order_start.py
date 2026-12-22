"""The operating-point start: tear the supply nets at their nearest source, solve the stages in wave order with a
memo of solved stages, then run ordinary Newton under the ordinary test. A chain of inverters on resistive rails.
Topic: 03-operating-point-and-newton.md. Sources: r3 prelayout P4; r5 timeloop R2, R3; r5 small S4; DECISIONS ST1, ST5.
Command: python3 -I wave_order_start.py"""
import numpy as np
UT, VDD = 0.0259, 1.0

def F(x):
    s = np.logaddexp(0, x / 2); return s * s, s / (1 + np.exp(-x / 2))

def mos(vg, vd, vs, k=1e-6, vt=0.3, n=1.3):
    """EKV drain current and its partials by gate, drain, source"""
    p = (vg - vt) / n; a, da = F((p - vs) / UT); b, db = F((p - vd) / UT)
    return k * (a - b), k * (da - db) / (n * UT), k * db / UT, -k * da / UT

evals = 0
def stage(vin, v, up, dn):
    """one inverter: current out of its output, and the partials by input, output, upper rail, lower rail"""
    global evals; evals += 2 * np.size(vin)
    i1, g1, d1, s1 = mos(vin - dn, v - dn, 0.0)
    i2, g2, d2, s2 = mos(up - vin, up - v, 0.0)
    return i1 - i2, i1, i2, g1 + g2, d1 + d2, g2 + d2, g1 + d1

N, R = 60, 20.0                                              # rail resistance between taps, ohm
def system(x, vin, load=1e-5):
    """unknowns: outputs, upper rail nodes, lower rail nodes; each rail is fed at its first tap"""
    v, up, dn = x[:N], x[N:2 * N], x[2 * N:]
    inp = np.r_[vin, v[:-1]]; r = np.arange(N)
    I, i1, i2, gi, go, gu, gd = stage(inp, v, up, dn)
    f = np.r_[I, np.zeros(2 * N)]; J = np.zeros((3 * N, 3 * N))
    J[r, r] = go; J[r[1:], r[:-1]] = gi[1:]; J[r, N + r] = -gu; J[r, 2 * N + r] = -gd
    for off, other, sign in ((N, VDD, 1), (2 * N, 0.0, -1)):    # rail KCL: wire, the stage's current, a bleed resistor
        rail = x[off:off + N]; g = 1 / R
        for k in range(N):
            f[off + k] += g * (rail[k] - (rail[k - 1] if k else other)); J[off + k, off + k] += g
            if k: J[off + k, off + k - 1] -= g
            if k + 1 < N: f[off + k] += g * (rail[k] - rail[k + 1]); J[off + k, off + k] += g; J[off + k, off + k + 1] -= g
        f[off:off + N] += sign * load * (up - dn)
        J[off + r, N + r] += sign * load; J[off + r, 2 * N + r] -= sign * load
    _, ga, da, _ = mos(up - inp, up - v, 0.0)                 # each device's current also flows in its rail
    f[N:2 * N] += i2; J[N + r, N + r] += ga + da; J[N + r, r] -= da; J[N + r[1:], r[:-1]] -= ga[1:]
    _, gb, db, _ = mos(inp - dn, v - dn, 0.0)
    f[2 * N:] -= i1; J[2 * N + r, 2 * N + r] += gb + db; J[2 * N + r, r] -= db; J[2 * N + r[1:], r[:-1]] -= gb[1:]
    return f, J

def newton(x, vin, gmin=0.0, cap=60):
    for it in range(1, cap):
        f, J = system(x, vin); f[:N] += gmin * x[:N]; J[np.arange(N), np.arange(N)] += gmin
        dx = np.linalg.solve(J, -f); new = x + np.clip(dx, -0.3, 0.3)
        if it > 1 and np.all(np.abs(dx) <= 1e-3 * np.maximum(np.abs(new), np.abs(x)) + 1e-6): return new, it
        x = new
    return None, cap

def ladder(vin):
    """plain Newton from zero, then gmin stepping, its factor cut to the root where a rung fails (dynamic_gmin's idea)"""
    x, total = newton(np.zeros(3 * N), vin)
    if x is not None: return x, total
    x, g, factor = np.zeros(3 * N), 1e-3, 3.0
    y, it = newton(x, vin, g); total += it; x = y
    while factor > 1.0001:
        trial = 0.0 if g < 1e-12 else g / factor
        y, it = newton(x, vin, trial); total += it
        if y is None: factor = factor ** 0.5; continue
        x, g, factor = y, trial, min(factor ** 1.5, 10.0)
        if g == 0: return x, total
    raise SystemExit("gmin stepping failed")

def start(vin):
    """rails at their nearest source; stages in wave order; a stage starts from the nearest solved one, or copies it"""
    memo, out = [], []
    for _ in range(N):
        near = min(memo, key=lambda m: abs(m[0] - vin)) if memo else (9.0, 0.5)
        v = near[1]
        if abs(near[0] - vin) > 1e-6:
            for _ in range(60):
                I, _, _, _, go, _, _ = stage(vin, v, VDD, 0.0); d = np.clip(-I / go, -0.2, 0.2); v += d
                if abs(d) < 1e-9: break
            memo.append((vin, v))
        out.append(v); vin = v
    return np.r_[out, np.full(N, VDD), np.zeros(N)], len(memo)

for vin in (0.0, 0.42):
    evals = 0; cold, it_cold = ladder(vin); e_cold = evals
    evals = 0; x0, solved = start(vin); e_pass = evals; warm, it_warm = newton(x0, vin)
    drop = (VDD - warm[N:2 * N].min()) * 1e3
    print(f"input {vin:.2f} V, rail drop {drop:5.1f} mV: from zero {it_cold} iterations, {e_cold} evaluations; "
          f"torn start {it_warm} iterations, {evals} ({e_pass} in the pass, {solved} of {N} stages solved)")
    assert np.abs(cold - warm).max() < 2e-3 and it_warm <= 5 and it_cold > 3 * it_warm and solved < N // 2
