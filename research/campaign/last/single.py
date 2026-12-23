#!/usr/bin/env python3
"""B4-f32: the first level of r2-B4 in single precision (24 bits; 18 stands for a real f32 kernel's own errors).

    LIB=<folder with libmismatch.so> python3 single.py

Level 1 is one chord pass less the linear model, on the amplifier's offset with real BSIM4. The f32 level needs one more
level, f64 less f32, on a few samples; its variance over level 1's says how few. Kill line in KILL.md: over 0.01.
"""
import ctypes, math, os
import numpy as np

P = ctypes.POINTER(ctypes.c_double)
lib = ctypes.CDLL(os.path.join(os.environ["LIB"], "libmismatch.so"))


def offset(units, x, passes, bits=53):
    x, y = np.ascontiguousarray(x), np.zeros(len(x))
    lib.ota(units, ctypes.c_long(8), np.zeros((8, x.shape[1])).ctypes.data_as(P), 0, np.zeros(8).ctypes.data_as(P))   # the nominal point, in f64
    lib.keep_bits(bits)
    lib.ota(units, ctypes.c_long(len(x)), x.ctypes.data_as(P), passes, y.ctypes.data_as(P))
    lib.keep_bits(53)
    return y * 1e3


for units in (1, 12):
    d = 10 * units
    for volts in (.0015, .003, .0075):
        scale = np.tile([volts, 2 * volts], 5 * units) * math.sqrt(units)
        z = np.random.default_rng(7).standard_normal((1 << (14 if units == 1 else 11), d)) * scale
        h = 1e-5
        up = np.vstack([h * np.eye(d), -h * np.eye(d)])
        y = offset(units, up, 0)
        line = z @ ((y[:d] - y[d:]) / (2 * h))
        full = offset(units, z, 0)
        passes = [offset(units, z, k) for k in (1, 2, 3)]
        level = [np.var(passes[0] - line), np.var(passes[1] - passes[0]), np.var(passes[2] - passes[1]), np.var(full - passes[2])]
        out = f"{d:3d} parameters, {1e3 * volts:.1f} mV: spread {full.std():.3f} mV; variance of level 2, 3 and the rest over level 1's: " + ", ".join(f"{v / level[0]:.2g}" for v in level[1:])
        # Work of a sample at each level (passes), best shares: cost = (sum of sqrt(variance x work))^2, f32 passes at half.
        cost = lambda pairs: sum(math.sqrt(v * w) for v, w in pairs) ** 2
        f64 = cost([(level[0], 1), (level[1], 2), (level[2], 3), (level[3], 5)])
        for bits in (24, 18):
            one = offset(units, z, 1, bits)
            error = np.var(one - passes[0])
            f32 = cost([(np.var(one - line), .5), (error, 1.5), (level[1], 2), (level[2], 3), (level[3], 5)])
            out += f"; {bits} bits: error over level 1 {error / level[0]:.1g}, {f64 / f32:.2f}x less work than the levels in f64, {np.var(full - line) * 5 / f32:.2f}x than r1-A5"
        print(out, flush=True)
