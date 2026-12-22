"""First-order replay: a transistor whose terminals moved at most vntol since it was last evaluated keeps its linear
model, I = I_ref + g (v - v_ref). The reference is the last EVALUATED point, so the error does not accumulate.
A 50-stage chain (quiet: one edge travels) and 40 busy inverters: same iterations, waveforms within 1e-9 V.
Topic: 04-transient-and-time.md. Source: r5 timeloop section 2.1 (R1), r5 small section 2 (kink rule).
Command: python3 -I replay_first_order.py"""
import numpy as np
UT, VDD, VNTOL, RELTOL = 0.0259, 1.0, 1e-6, 1e-3

def F(x):
    s = np.logaddexp(0, x / 2); return s * s, s / (1 + np.exp(-x / 2))

def mos(vg, vd, k=7e-7, vt=0.3, n=1.3):
    p = (vg - vt) / n; a, da = F(p / UT); b, db = F((p - vd) / UT); m = 1 + 0.05 * np.sqrt(vd * vd + 1e-4)
    return k * (a - b) * m, k * (da - db) / (n * UT) * m, k * db / UT * m + k * (a - b) * 0.05 * vd / np.sqrt(vd * vd + 1e-4)

class Devices:
    """n inverters, two transistors each; every transistor keeps its reference point, current and conductances"""
    def __init__(s, n, threshold):
        s.v = np.full((2, 2, n), 9.0); s.f = np.zeros((2, n)); s.g = np.zeros((2, 2, n)); s.limit = threshold; s.evals = 0
    def current(s, vin, vout):
        v = np.array([[vin, vout], [VDD - vin, VDD - vout]])
        moved = np.abs(v - s.v).max(axis=1)
        flip = np.sign(v[:, 1]) != np.sign(s.v[:, 1])           # a charge or current may kink where Vds changes sign
        wake = (moved > s.limit) | flip
        for t in (0, 1):
            w = np.flatnonzero(wake[t]); s.evals += len(w)
            s.f[t, w], s.g[t, 0, w], s.g[t, 1, w] = mos(v[t, 0, w], v[t, 1, w]); s.v[t][:, w] = v[t][:, w]
        i = s.f + (s.g * (v - s.v)).sum(axis=1)
        return i[0] - i[1], s.g[0, 0] + s.g[1, 0], s.g[0, 1] + s.g[1, 1]

def pulse(t, delay, rise, width, period):
    p = (t - delay) % period if t >= delay else -1.0
    return 0.0 if p < 0 else min(1.0, p / rise) if p < rise + width else max(0.0, 1 - (p - rise - width) / rise)

def transient(chain, n, threshold, h=1e-12, steps=300):
    dev = Devices(n, threshold); C = 1.2e-15
    x = np.where(np.arange(n) % 2 == 0, VDD, 0.0) if chain else np.full(n, VDD)
    source = (lambda t, v: np.r_[pulse(t, 2e-11, 1e-11, 1.5e-10, 4e-10), v[:-1]]) if chain else \
             (lambda t, v: np.array([pulse(t, 1e-12 * (k % 13), 1.2e-11, 3e-11, 9e-11) for k in range(n)]))
    before, rate, iterations, wave = x, -dev.current(source(0.0, x), x)[0], 0, [x]
    for step in range(1, steps + 1):
        y = 2 * x - before                                     # SPICE's linear prediction
        for it in range(1, 50):
            iterations += 1
            I, gin, gout = dev.current(source(step * h, y), y)
            r = 2 * C / h * (y - x) - rate + I
            J = np.diag(2 * C / h + gout)
            if chain: J[np.arange(1, n), np.arange(n - 1)] += gin[1:]
            new = y - np.linalg.solve(J, r)
            ok = np.all(np.abs(new - y) <= RELTOL * np.maximum(np.abs(new), np.abs(y)) + VNTOL)
            if ok and it > 1: break
            y = new
        before, x, rate = x, y, 2 * C / h * (y - x) - rate      # publish the point last linearised at
        wave.append(x)
    return np.array(wave), iterations, dev.evals

for name, chain, n in (("quiet chain", True, 50), ("busy inverters", False, 40)):
    full, it0, e0 = transient(chain, n, -1.0)
    kept, it1, e1 = transient(chain, n, VNTOL)
    worst = np.abs(full - kept).max()
    print(f"{name:15s} iterations {it0} and {it1}; evaluations {e0} and {e1} ({e0 / e1:.1f}x fewer); worst waveform change {worst:.1e} V")
    assert it0 == it1 and worst < 1e-9 and e1 < e0
