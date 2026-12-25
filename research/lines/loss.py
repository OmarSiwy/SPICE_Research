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
    """The netlist of a line between `ends`, two pairs of nodes: resistors, capacitors, currents steered by volts, and two ideal lines, one a
    direction, matched at both ends. A leak of 1e-9 R/L holds it together at rest."""
    a, z, delay = r / l, math.sqrt(l / c), length * math.sqrt(l * c)
    leak, k = 1e-9 * a, math.exp(-1e-9 * a * delay)
    x, g, k0, w = weights(a * delay, terms)
    out = []

    def source(name, into, out_of, plus, minus, siemens):
        out.append(f"g{name} {out_of} {into} {plus} {minus} {siemens:.15g}")

    for i_end, (p, m) in enumerate(ends):
        # j: where the wave b = 2 Iy - W is sent from; r: z times the wave that arrives; a: z W, what is left of it, which enters the port.
        e = f"{name}{i_end}"
        out += [f"r{node}{e} {node}{e} 0 {z:.15g}" for node in "jra"]
        source(f"w{e}", p, m, f"a{e}", "0", 1 / z)
        source(f"b{e}", f"j{e}", "0", "0", f"a{e}", 2 / z)
        source(f"k{e}", f"a{e}", "0", f"r{e}", "0", k * k0 / z)
        for i in range(len(x)):
            y, h, farads = f"y{e}_{i}", f"h{e}_{i}", g[i] / (z * x[i] * a)
            out += [f"ry{e}_{i} {p} {y} {z / g[i]:.15g}", f"cy{e}_{i} {y} {m} {farads:.15g}", f"rl{e}_{i} {y} {m} {1 / (farads * leak):.15g}"]
            source(f"s{e}_{i}", f"j{e}", "0", p, y, 4 * g[i] / z)
            farads = 1 / (z * x[i] * a)
            out += [f"rh{e}_{i} {h} 0 {1 / (1 / z + farads * leak):.15g}", f"ch{e}_{i} {h} 0 {farads:.15g}"]
            source(f"h{e}_{i}", h, "0", f"r{e}", "0", 1 / z)
            source(f"a{e}_{i}", f"a{e}", "0", h, "0", k * w[i] / z)
    return "\n".join(out + [f"t{name}{e} j{name}{e} 0 r{name}{1 - e} 0 z0={z:.15g} td={delay:.15g} rel=0.9" for e in (0, 1)]) + "\n"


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


def divided(loss, s, source, load, terms=None, leak=1e-9):
    """The far end's share of a source, resistances in units of z: by the telegraph equation, or by the rule. L and C are 1, G is `leak` and R is
    1 + `leak`, so that R/L - G/C is the 1 that `s` counts in, and the length is `loss`."""
    if terms is None:
        turn, y = loss * np.sqrt((1 + leak + s) * (leak + s)), np.sqrt((leak + s) / (1 + leak + s))
        arrives = np.exp(-turn)
    else:
        x, g, k0, w = weights(loss, terms)
        s = s + leak
        y = (g * s[:, None] / (s[:, None] + x)).sum(1)
        arrives = np.exp(-loss * s) * (k0 + (w * x / (s[:, None] + x)).sum(1))
    own, other = y * (1 + arrives**2) / (1 - arrives**2), 2 * y * arrives / (1 - arrives**2)
    return other / source / ((own + 1 / source) * (own + 1 / load) - other**2)


if __name__ == "__main__":
    s = 1j * np.concatenate([[0], np.logspace(-6, 5, 3000)])
    for loss in (0.008, 0.1, 1.45, 6, 30):
        for leak in (1e-9, 0.01, 1, 100):
            cases = [(divided(loss, s, *ends, leak=leak), divided(loss, s, *ends, terms=12, leak=leak)) for ends in ((1, 1), (1, 1e9), (0.01, 1e9), (20, 20))]
            off, rest = max(abs(a - b).max() for a, b in cases), max(abs(a[0] - b[0]) for a, b in cases)
            print(f"R/L - G/C times the delay {loss}, G/C {leak} of it: {len(weights(loss)[0])} terms, {off:.1e} off in frequency, {rest:.1e} at rest")
            assert off < 5e-4 and rest < 2e-4
