"""A line with loss as resistors, capacitors, controlled sources and one ideal line: the weights by formula, the netlist, and the exact answer.
`python3 loss.py` checks the rule against the telegraph equation in frequency and at rest; `parts` is what the reader is to write. Needs numpy."""
import math
import numpy as np


def weights(loss, terms=12):
    """`loss` = R/L times the delay, twice the nepers. Per term: x (its rate in R/L), its share g of the wave admittance, its share w of
    what a wave loses beside its delay; and k0, what arrives at once. The cut from -R/L to 0 is x = sech^2 v, in equal steps of v."""
    n = terms + int(3 * math.sqrt(loss) + 0.5)
    h = 7.6 / n
    v = (np.arange(n) + 0.5) * h
    s, t = 1 / np.cosh(v), np.tanh(v)
    x = s * s
    g = 2 / np.pi * h * s
    g[-1] += 1 - g.sum()
    w = 2 / np.pi * h * t * np.exp(-loss * x) * np.sin(loss * s * t)
    k0 = math.exp(-loss / 2)
    # Two weights are set: the shares sum to one, and at rest the ends are R len apart, (loss + sum w/x) / sum g/x = loss.
    w[-2:] = np.linalg.solve([[1, 1], [1 / x[-2], 1 / x[-1]]], [1 - k0 - w[:-2].sum(), loss * (g / x).sum() - loss - (w[:-2] / x[:-2]).sum()])
    return x, g, k0, w


def parts(name, ends, r, l, c, length, terms=12):
    """The netlist of a line between `ends`, two pairs of nodes. A leak of 1e-9 R/L holds it together at rest."""
    a, z, delay = r / l, math.sqrt(l / c), length * math.sqrt(l * c)
    leak, out = 1e-9 * a, []
    k = math.exp(-leak * delay)
    x, g, _, w = weights(a * delay, terms)

    def branch(kind, e, i, node, back, siemens):
        farads = siemens / (x[i] * a)
        m = f"{kind}{e}_{i}"
        out.extend((f"r{m} {node} {m} {1 / siemens:.15g}", f"c{m} {m} {back} {farads:.15g}", f"rl{m} {m} {back} {1 / (farads * leak):.15g}"))

    for i_end, (p, m) in enumerate(ends):
        e = f"{name}{i_end}"
        out.append(f"vy{e} {p} q{e} 0")
        for i in range(len(x)):
            branch("y", e, i, f"q{e}", m, g[i] / z)
            if w[i] != 0:
                branch("h", e, i, f"f{'p' if w[i] > 0 else 'n'}{e}", "0", abs(w[i]) / z)
        # The ideal line's end j: v = z Iy + i/2, less what the leak took on the way. Out of it comes f = k (v - z It), and (f - i) / z enters the port.
        out += [f"hj{e} j{e} u{e} vy{e} {z:.15g}", f"hu{e} u{e} n{e} vp{e} {z / 2:.15g}", f"hv{e} n{e} o{e} vn{e} {-z / 2:.15g}"]
        out += [f"ek{e} o{e} 0 f{e} 0 {(1 / k - 1) / 2:.15g}", f"vt{e} j{e} i{e} 0", f"ef{e} g{e} 0 j{e} 0 {k:.15g}", f"hf{e} f{e} g{e} vt{e} {-z * k:.15g}"]
        out += [f"vp{e} f{e} fp{e} 0", f"vn{e} f{e} fn{e} 0", f"rn{e} fn{e} 0 1e12"]
        out += [f"ga{e} {m} {p} f{e} 0 {1 / z:.15g}", f"fp{e} {p} {m} vp{e} 1", f"fn{e} {m} {p} vn{e} 1"]
    return "\n".join(out + [f"t{name} i{name}0 0 i{name}1 0 z0={z:.15g} td={delay:.15g} rel=0.9"]) + "\n"


def exact(times, r, l, c, length, source, load, edge, start=1e-9):
    """Volts at both ends for a step of 1 V with an edge behind `source` ohms, `load` ohms at the end: Laplace's answer, inverted by a damped Fourier sum."""
    n, span = 1 << 20, 4 * max(times)  # with an eighth of these the corners of an edge are 0.7 mV wrong
    damping = 12 / span
    s = damping + 2j * np.pi * np.fft.rfftfreq(n, span / n)
    turn, y = np.sqrt((r + s * l) * s * c) * length, np.sqrt(s * c / (r + s * l))
    with np.errstate(all="ignore"):
        near = np.cosh(turn) + np.sinh(turn) / y / load
        below = near + source * (y * np.sinh(turn) + np.cosh(turn) / load)
        volts = [np.nan_to_num((1 - np.exp(-s * edge)) / (s * s * edge) * np.exp(-s * start) * v / below) for v in (near, 1)]
    t = np.arange(n) * span / n
    return [np.interp(times, t, np.fft.irfft(v, n) * n / span * np.exp(damping * t)) for v in volts]


def divided(loss, s, source, load, terms=None):
    """The far end's share of a source, resistances in units of z, `s` in R/L: exact, or by the rule."""
    if terms is None:
        turn, y = loss * np.sqrt(s * (s + 1)), np.sqrt(s / (s + 1))
        arrives = np.exp(-turn)
    else:
        x, g, k0, w = weights(loss, terms)
        s = s + 1e-9
        y = (g * s[:, None] / (s[:, None] + x)).sum(1)
        arrives = np.exp(-loss * s) * (k0 + (w * x / (s[:, None] + x)).sum(1))
    own, other = y * (1 + arrives**2) / (1 - arrives**2), 2 * y * arrives / (1 - arrives**2)
    return other / source / ((own + 1 / source) * (own + 1 / load) - other**2)


if __name__ == "__main__":
    s = 1j * np.logspace(-6, 5, 3000)
    for loss in (0.008, 0.1, 1.45, 6, 30):
        off = max(abs(divided(loss, s, *ends) - divided(loss, s, *ends, terms=12)).max() for ends in ((1, 1), (1, 1e9), (0.01, 1e9), (20, 20)))
        rest = abs(divided(loss, np.array([0j]), 1, 1, terms=12)[0] - 1 / (2 + loss))
        print(f"loss {loss}: {len(weights(loss)[0])} terms, {off:.1e} off in frequency, {rest:.1e} at rest")
        assert off < 5e-4 and rest < 1e-6
