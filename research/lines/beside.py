"""The second form of a line with loss: `loss.py`'s terms kept beside the matrix. Per end one conductance that depends on the step and one
known current; what an end sent is read one delay later, as line-t reads it. `python3 beside.py` holds it against the exact answer. Needs numpy."""
import math
import numpy as np
import loss


def run(aT, source, load, edge, end, longest, start=1e-9, z=50.0, delay=1e-9, before=0.0):
    """Points (time, volts at either end) for a step from `before` to 1 V; steps double from a small one behind every corner, to half a delay at most."""
    x, g, k0, w = loss.weights(aT)
    rate = x * aT / delay
    drive = lambda t: before + (1 - before) * min(max((t - start) / edge, 0), 1)
    # At rest the terms of the admittance stand at the volts, those of the loss at what arrives, and that is the current itself.
    amperes = before / (source + aT * z + load)
    volts = np.array([before - amperes * source, amperes * load])
    arrived = np.array([-amperes, amperes])
    u, y = np.tile(volts, (len(x), 1)), np.tile(arrived, (len(x), 1))
    times, sent = [-2 * delay, -delay, 0.0], [-arrived] * 3
    corners = sorted({start, start + edge, end} | {c + k * delay for c in (start, start + edge) for k in range(1, int(end / delay) + 1) if c + k * delay < end})
    t, step, points = 0.0, 1e-12, [(0.0, *volts)]
    while t < end * (1 - 1e-12):
        corner = next(c for c in corners if c > t * (1 + 1e-13) + 1e-18)
        step = min(step, longest, delay / 2)
        lands = t + step >= corner * (1 - 1e-13)
        now = corner if lands else t + step
        h = now - t
        # line-t's reading of the past: the parabola through three points, the other end's.
        past = now - delay
        k = min(max(2, np.searchsorted(times, past)), len(times) - 1)
        known = times[k - 2 : k + 1]
        share = [math.prod((past - known[m]) / (known[j] - known[m]) for m in range(3) if m != j) for j in range(3)]
        arrives = sum(s * v for s, v in zip(share, sent[k - 2 : k + 1]))[::-1]
        # Each term over a step in which what drives it is a straight line, exactly.
        stays, moves = np.exp(-rate * h), -np.expm1(-rate * h)
        ramp = 1 - moves / (rate * h)
        y = stays[:, None] * y + moves[:, None] * arrived + ramp[:, None] * (arrives - arrived)
        wave = k0 * arrives + w @ y
        siemens = (1 - g @ ramp) / z
        history = (g @ (stays[:, None] * u + (moves - ramp)[:, None] * volts)) / z
        solved = (np.array([drive(now) / source, 0.0]) + history + wave) / (np.array([1 / source, 1 / load]) + siemens)
        u = stays[:, None] * u + moves[:, None] * volts + ramp[:, None] * (solved - volts)
        sent.append(2 * (siemens * solved - history) - wave)
        times.append(now)
        volts, arrived, t = solved, arrives, now
        points.append((t, *volts))
        step = delay / 200 if lands else 2 * step
    return np.array(points)


if __name__ == "__main__":
    for aT in (0.1, 1, 6):
        for load in (50.0, 1e9):
            for edge in (1e-10, 1e-8):
                got = run(aT, 50.0, load, edge, 20e-9, 4e-10)
                want = loss.exact(got[:, 0], aT * 50, 5e-8, 2e-11, 1.0, 50.0, load, edge)
                off = max(abs(got[:, 1] - want[0]).max(), abs(got[:, 2] - want[1]).max())
                print(f"loss {aT}, load {load:.0e}, edge {edge:.0e}: {off:.1e} V off in {len(got)} points")
                assert off < 3e-3
    still = run(1, 50.0, 50.0, 1e-10, 50e-9, 4e-10, start=30e-9, before=0.4)
    moved = abs(still[still[:, 0] < 30e-9][:, 1:] - still[0, 1:]).max()
    print(f"at rest at 0.4 V for 30 ns: moved by {moved:.1e} V")
    assert moved < 1e-14
