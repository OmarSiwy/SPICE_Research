#!/usr/bin/env python3
"""Periodic steady state on small circuits, in counts: D-P4b, D-P6c, RQ-39, Y3c. Units: V, mA, mS, pF, ns, uH.

periodic.py border|complex|choose|envelope
"""
import sys

import numpy as np

UT, SLOPE = 0.02585, 1.3


def soft(u):
    """F(u) = ln^2(1 + exp(u / 2UT)) and its slope."""
    a = np.logaddexp(0, u / (2 * UT))
    return a * a, a / UT * -np.expm1(-a)


class Circuit:
    def __init__(self):
        self.names, self.g, self.c, self.mos, self.sources, self.loads = {"0": -1}, [], [], [], [], []

    def node(self, name): return self.names.setdefault(name, len(self.names) - 1)
    def r(self, a, b, kohm): self.g.append((self.node(a), self.node(b), 1 / kohm))
    def cap(self, a, b, pf): self.c.append((self.node(a), self.node(b), pf))

    def l(self, a, b, uh):
        """Its current is an unknown: L di/dt - (va - vb) = 0."""
        k = self.node(f"i{len(self.names)}")
        self.loads.append((self.node(a), self.node(b), k, uh))

    def source(self, a, wave, kohm=0.05):
        """A voltage behind a small resistance, so that every unknown is a node's."""
        self.g.append((self.node(a), -1, 1 / kohm))
        self.sources.append((self.node(a), wave, 1 / kohm))

    def nmos(self, d, g, s, k=2.0, cg=0.002): self.mos.append((self.node(d), self.node(g), self.node(s), k, 0, cg))
    def pmos(self, d, g, s, k=2.0, cg=0.002): self.mos.append((self.node(d), self.node(g), self.node(s), k, 1, cg))

    def ready(self, supply=1.2):
        n = self.n = len(self.names) - 1
        self.G0, self.C0, self.supply = np.zeros((n, n)), np.zeros((n, n)), supply
        for m, items in ((self.G0, self.g), (self.C0, self.c)):
            for a, b, v in items:
                for i, j, s in ((a, a, v), (b, b, v), (a, b, -v), (b, a, -v)):
                    if i >= 0 and j >= 0: m[i, j] += s
        for a, b, k, uh in self.loads:
            self.C0[k, k] += uh
            for i, s in ((a, 1), (b, -1)):
                if i >= 0: self.G0[i, k] += s; self.G0[k, i] -= s
        self.evaluations = 0
        return self

    def share(self):
        """Of the unknowns, those a device's current or charge depends on or enters."""
        return len({i for m in self.mos for i in m[:3] if i >= 0}) / self.n

    def drive(self, t):
        b = np.zeros((len(t), self.n))
        for a, wave, g in self.sources: b[:, a] += g * (wave(t) if callable(wave) else wave)
        return b

    def evaluate(self, x):
        """At samples x[s, n]: currents f, charges q, G and C."""
        S = len(x)
        self.evaluations += S * len(self.mos)
        f, q = x @ self.G0.T, x @ self.C0.T
        G, C = np.broadcast_to(self.G0, (S, self.n, self.n)).copy(), np.broadcast_to(self.C0, (S, self.n, self.n)).copy()
        full = np.concatenate([x, np.zeros((S, 1))], 1)
        for d, g, s, k, p, cg in self.mos:
            sign = -1 if p else 1
            rail = self.supply if p else 0
            vd, vg, vs = (sign * (full[:, i] - rail) for i in (d, g, s))
            pinch = (vg - 0.35) / SLOPE
            (fa, da), (fb, db) = soft(pinch - vs), soft(pinch - vd)
            scale = 2 * SLOPE * k * UT * UT
            current, gm, gd, gs = scale * (fa - fb), scale * (da - db) / SLOPE, scale * db, -scale * da
            for i, way in ((d, 1), (s, -1)):
                if i < 0: continue
                f[:, i] += way * sign * current
                for j, v in ((g, gm), (d, gd), (s, gs)):
                    if j >= 0: G[:, i, j] += way * v
            # Gate charge to ground: it doubles over the threshold.
            if g >= 0:
                u = (vg - 0.35) / 0.1
                q[:, g] += sign * cg * (1.5 * vg + 0.05 * np.logaddexp(u, -u))
                C[:, g, g] += cg * (1.5 + 0.5 * np.tanh(u))
        return f, q, G, C


def transient(c, x, t0, t1, steps, keep=False):
    """Fixed steps, trapezoidal after two of backward Euler. Returns the end, or the path, and the Newton iterations."""
    h, out = (t1 - t0) / steps, [x]
    f, q, _, _ = c.evaluate(x[None])
    b = c.drive(np.array([t0]))[0]
    f, q = f[0], q[0]
    newton = 0
    for k in range(1, steps + 1):
        tr = k > 2
        ahead = c.drive(np.array([t0 + k * h]))[0]
        a = 2 / h if tr else 1 / h
        known = a * q - ((f - b) if tr else 0)
        for _ in range(50):
            F, Q, G, C = c.evaluate(x[None])
            dx = np.clip(np.linalg.solve(G[0] + a * C[0], known + ahead - F[0] - a * Q[0]), -.5, .5)
            x = x + dx
            newton += 1
            if np.max(np.abs(dx)) < 1e-6: break
        F, Q, _, _ = c.evaluate(x[None])
        c.evaluations -= len(c.mos)                          # a simulator keeps the last iterate's
        f, q, b = F[0], Q[0], ahead
        out.append(x)
    return (np.array(out), newton) if keep else (x, newton)


def gmres(apply, precondition, b, tolerance, most=400):
    """Right-preconditioned, full. Returns x and its iterations."""
    beta = np.linalg.norm(b)
    if beta <= tolerance: return np.zeros_like(b), 0
    V, Z, H = [b / beta], [], np.zeros((most + 1, most), dtype=b.dtype)
    for j in range(most):
        Z.append(precondition(V[j]))
        w = apply(Z[j])
        for _ in range(2):
            for i, v in enumerate(V):
                h = np.vdot(v, w); H[i, j] += h; w = w - h * v
        H[j + 1, j] = np.linalg.norm(w)
        e = np.zeros(j + 2, dtype=b.dtype); e[0] = beta
        y, *_ = np.linalg.lstsq(H[:j + 2, :j + 1], e, rcond=None)
        if np.linalg.norm(e - H[:j + 2, :j + 1] @ y) <= tolerance or abs(H[j + 1, j]) < 1e-14 * beta: break
        V.append(w / H[j + 1, j])
    return sum(z * a for z, a in zip(Z, y)), j + 1


def rates(S, w):
    """The derivative's factor of each harmonic of an odd number of samples."""
    return 1j * w * np.fft.fftfreq(S, 1 / S)


class Balance:
    """Harmonic balance as src/analysis/periodic/balance.zig: collocation, GMRES, the period's mean as preconditioner."""
    def __init__(self, c, x, period, pinned=None, slow=None, border=False):
        self.c, self.x, self.w, self.pinned, self.slow, self.border = c, x.copy(), 2 * np.pi / period, pinned, slow, border
        self.newton, self.krylov = 0, 0

    def d(self, q): return np.fft.ifft(rates(len(q), self.w)[:, None] * np.fft.fft(q, axis=0), axis=0).real

    def linearise(self):
        S = len(self.x)
        t = np.arange(S) * 2 * np.pi / self.w / S
        f, q, self.G, self.C = self.c.evaluate(self.x)
        self.dq = self.d(q)
        R = f + self.dq - self.c.drive(t)
        if self.slow:
            h, before = self.slow
            R, self.G = R + (q - before) / h, self.G + self.C / h
        k = rates(S, self.w)[:, None, None]
        self.inverse = np.linalg.inv(self.G.mean(0) + k * self.C.mean(0))
        return R

    def apply(self, v): return np.einsum("sij,sj->si", self.G, v) + self.d(np.einsum("sij,sj->si", self.C, v))
    def mean(self, v): return np.fft.ifft(np.einsum("kij,kj->ki", self.inverse, np.fft.fft(v, axis=0)), axis=0).real

    def solve(self, relative=1e-3, absolute=1e-6, most=60, limit=0.3, linear=1e-3):
        shape = self.x.shape
        for _ in range(most):
            self.newton += 1
            R = self.linearise()
            if self.pinned is None:
                dx, count = gmres(lambda v: self.apply(v.reshape(shape)).ravel(), lambda v: self.mean(v.reshape(shape)).ravel(),
                                  -R.ravel(), linear * np.linalg.norm(R))
                dw = 0
            else:
                p, level = self.pinned
                column = self.dq / self.w
                b = np.append(-R.ravel(), level - self.x[0, p])
                behind = self.mean(column) if self.border else None

                def matrix(v): return np.append((self.apply(v[:-1].reshape(shape)) + v[-1] * column).ravel(), v[:-1].reshape(shape)[0, p])

                def precondition(v):
                    y = self.mean(v[:-1].reshape(shape))
                    if not self.border: return np.append(y.ravel(), v[-1])
                    step = (y[0, p] - v[-1]) / behind[0, p]
                    return np.append((y - step * behind).ravel(), step)
                dx, count = gmres(matrix, precondition, b, linear * np.linalg.norm(b))
                dx, dw = dx[:-1], dx[-1]
            self.krylov += count
            dx = dx.reshape(shape)
            largest = np.max(np.abs(dx))
            cut = min(1, limit / max(largest, 1e-300), .2 * self.w / abs(dw) if dw else 1)
            self.x, self.w = self.x + cut * dx, self.w + cut * dw
            if cut == 1 and np.all(np.abs(dx) <= relative * np.abs(self.x) + absolute) and abs(dw) <= relative * self.w: return True
        return False


def inverter(c, a, y, k=2.0, load=0.004):
    c.nmos(y, a, "0", k); c.pmos(y, a, "vdd", k); c.cap(y, "0", load)


def ring(n):
    c = Circuit(); c.source("vdd", 1.2)
    for k in range(n): inverter(c, f"o{(k - 1) % n}", f"o{k}", 2.0 * (1 + .1 * k / n))
    return c.ready(), "o0", 0.6, .02 * n


def lc():
    c = Circuit(); c.source("vdd", 1.2)
    for a, b in (("p", "m"), ("m", "p")):
        c.l("vdd", a, 2e-3); c.cap(a, "0", .5); c.r(a, "vdd", 1.0); c.nmos(a, b, "tail", 8.0, .01)
    c.nmos("tail", "bias", "0", 8.0); c.source("bias", .6); c.cap("tail", "0", .05)
    inverter(c, "p", "b0"); inverter(c, "b0", "b1")
    return c.ready(), "p", 1.2, .2


def settle(made, periods=60, a=200):
    """A free oscillator after a long transient: one period of its waveform, and the period."""
    c, name, level, guess = made
    p = c.names[name]
    x = np.zeros(c.n)
    for n, i in c.names.items():
        if n == "vdd": x[i] = 1.2
        if n.startswith("o"): x[i] = 1.2 * (int(n[1:]) % 2) + .05
        if n in ("p", "m"): x[i] = 1.2 + (.05 if n == "p" else -.05)
    for _ in range(2):
        path, _ = transient(c, x, 0, periods * guess, periods * a, True)
        v = path[:, p] - level
        up = np.nonzero((v[:-1] < 0) & (v[1:] >= 0))[0]
        at = up + v[up] / (v[up] - v[up + 1])
        period = (at[-1] - at[-3]) / 2 * guess / a
        x, guess, periods = path[-1], period, 20
    path, _ = transient(c, x, 0, 3 * period, 3 * 400, True)
    v = path[:, p] - level
    first = np.nonzero((v[:-1] < 0) & (v[1:] >= 0))[0][0]
    return c, path[first:first + 401], period, (p, level)


def resample(path, S):
    at = np.arange(S) / S * (len(path) - 1)
    return np.array([np.interp(at, np.arange(len(path)), path[:, i]) for i in range(path.shape[1])]).T


def oscillators(): return {"lc": lc(), "ring3": ring(3), "ring9": ring(9)}


def border():
    total = np.zeros(2)
    for name, made in oscillators().items():
        c, path, period, pinned = settle(made)
        for K in (8, 16, 32):
            row = []
            for on in (False, True):
                b = Balance(c, resample(path, 2 * K + 1), period, pinned, border=on)
                ok = b.solve()
                row.append((ok, b.newton, b.krylov, 2 * np.pi / b.w))
            total += [r[2] / r[1] for r in row]
            print(f"{name:6s} K={K:2d}  without: {row[0][1]:2d} Newton {row[0][2]:4d} GMRES{'' if row[0][0] else ' FAILED'}   with: {row[1][1]:2d} Newton {row[1][2]:4d} GMRES{'' if row[1][0] else ' FAILED'}   periods {row[0][3]:.6g} {row[1][3]:.6g} ns", flush=True)
    print(f"GMRES a Newton step, summed: {total[0]:.1f} without, {total[1]:.1f} with: {total[0] / total[1]:.2f}x")


def mixer():
    c = Circuit(); c.source("vdd", 1.2)
    c.source("lo", lambda t: .6 + .5 * np.sin(2 * np.pi * t)); c.source("rf", .7)
    c.nmos("s", "rf", "0", 6.0); c.nmos("out", "lo", "s", 6.0); c.r("vdd", "out", 1.5); c.cap("out", "0", .05); c.cap("s", "0", .01)
    for k in range(6): c.r(f"f{k}" if k else "out", f"f{k + 1}", 1.0); c.cap(f"f{k + 1}", "0", .1)
    c.ready()
    x, _ = transient(c, np.zeros(c.n), 0, 20, 4000)
    path, _ = transient(c, x, 0, 1, 400, True)
    return c, path, 1.0, None


def complex_():
    sums = np.zeros(2)
    runs = {"mixer": mixer()} | {k: settle(m) for k, m in oscillators().items()}
    for name, (c, path, period, pinned) in runs.items():
        for K in (8, 32):
            b = Balance(c, resample(path, 2 * K + 1), period, pinned, border=True)
            solved = b.solve()
            b.linearise()
            S, n = b.x.shape
            counts = []
            for offset in np.geomspace(1e-4, .4, 10) * b.w:
                k = rates(S, b.w)[:, None, None] + 1j * offset
                inverse = np.linalg.inv(b.G.mean(0) + k * b.C.mean(0))

                def apply(v):
                    v = v.reshape(S, n)
                    Cv = np.einsum("sij,sj->si", b.C, v)
                    return (np.einsum("sij,sj->si", b.G, v) + np.fft.ifft(rates(S, b.w)[:, None] * np.fft.fft(Cv, axis=0), axis=0) + 1j * offset * Cv).ravel()

                def pre(v): return np.fft.ifft(np.einsum("kij,kj->ki", inverse, np.fft.fft(v.reshape(S, n), axis=0)), axis=0).ravel()
                def two(z): return np.concatenate([z.real, z.imag])
                def one(r): return r[:len(r) // 2] + 1j * r[len(r) // 2:]
                u = np.zeros((S, n), complex); u[:, min(3, n - 1)] = 1
                goal = 1e-3 * np.linalg.norm(u)
                _, whole = gmres(apply, pre, u.ravel(), goal)
                _, split = gmres(lambda r: two(apply(one(r))), lambda r: two(pre(one(r))), two(u.ravel()), goal)
                counts.append((split, whole))
            s = np.sum(counts, 0); sums += s
            print(f"{name:6s} K={K:2d}{'' if solved else ' (orbit not solved)'}  real of twice the size {s[0]:4d}   complex {s[1]:4d}   {s[0] / s[1]:.2f}x", flush=True)
    print(f"sum {sums[0]:.0f} {sums[1]:.0f}: {sums[0] / sums[1]:.2f}x")


def sine(t): return .6 + .25 * np.sin(2 * np.pi * t)


def pulse(t, edge=.01):
    u = np.mod(t, 1)
    return .1 + 1.0 * (np.clip((u - .1) / edge, 0, 1) - np.clip((u - .5) / edge, 0, 1))


def filter_(wave):
    """One amplifier in the middle of a ladder of 60 sections."""
    c = Circuit(); c.source("vdd", 1.2); c.source("a0", wave)
    for k in range(30): c.r(f"a{k}", f"a{k + 1}", .02); c.cap(f"a{k + 1}", "0", .05)
    c.nmos("b0", "a30", "0", 4.0); c.r("vdd", "b0", 1.0)
    for k in range(30): c.r(f"b{k}", f"b{k + 1}", .05); c.cap(f"b{k + 1}", "0", .02)
    return c.ready(), "b30"


def amplifiers(wave):
    """Ten stages with resistor loads, each biased by its own feedback."""
    c = Circuit(); c.source("vdd", 1.2); c.source("in", wave); c.r("in", "g0", 20)
    for k in range(10):
        c.nmos(f"d{k}", f"g{k}", "0", 1.0); c.r("vdd", f"d{k}", 1.0); c.r(f"d{k}", f"g{k}", 60)
        c.cap(f"d{k}", "0", .01)
        if k < 9: c.r(f"d{k}", f"g{k + 1}", 60)
    return c.ready(), "d9"


def switch(wave):
    """A switch into an LC filter: a converter without its loop."""
    c = Circuit(); c.source("vdd", 1.2); c.source("g", wave)
    inverter(c, "g", "x", 40.0)
    names = ["x"] + [f"y{k}" for k in range(20)]
    for k in range(20): c.l(names[k], names[k + 1], .02 if k == 0 else .001); c.cap(names[k + 1], "0", 5 if k == 0 else .05); c.r(names[k + 1], "0", 20)
    return c.ready(), "y19"


def shooting(c, x, period, steps):
    """Newton on x(T) = x(0) with the sensitivity carried along; returns the orbit, and its Newton iterations."""
    total = 0
    for turn in range(12):
        path, count = transient(c, x, 0, period, steps, True)
        total += count
        spent = c.evaluations
        _, _, G, C = c.evaluate(path)
        c.evaluations = spent                                # the slopes come with the last iteration of each step
        h, M = period / steps, np.eye(c.n)
        for k in range(1, steps + 1):
            if k > 2: M = np.linalg.solve(G[k] + 2 / h * C[k], (2 / h * C[k - 1] - G[k - 1]) @ M)
            else: M = np.linalg.solve(G[k] + 1 / h * C[k], 1 / h * C[k - 1] @ M)
        step = np.linalg.solve(np.eye(c.n) - M, path[-1] - x)
        x = x + np.clip(step, -1, 1)
        if np.max(np.abs(step)) < 1e-4: return path, total, turn + 1
    return path, total, None


def choose():
    print("circuit             share   HB: K, evaluations, rounds          shooting: steps, evaluations, rounds  fewer evaluations  the 10% rule says")
    wrong = 0
    for name, (make, wave) in {"filter, sine": (filter_, sine), "filter, pulses": (filter_, pulse), "amplifiers, sine": (amplifiers, sine),
                               "amplifiers, pulses": (amplifiers, pulse), "switch, sine": (switch, sine), "switch, pulses": (switch, pulse)}.items():
        c, out = make(wave)
        o = c.names[out]
        x, _ = transient(c, np.zeros(c.n), 0, 3, 300)
        fine, _, ok = shooting(c, x, 1.0, 6400)
        truth = fine[::64, o]
        swing = max(np.ptp(fine[:, o]), 1e-3)
        found = {}
        for steps in (25, 50, 100, 200, 400, 800, 1600):
            c.evaluations = 0
            path, rounds, ok = shooting(c, x, 1.0, steps)
            if ok and np.max(np.abs(np.interp(np.linspace(0, 1, 101), np.linspace(0, 1, steps + 1), path[:, o]) - truth)) < 1e-3 * swing:
                found["shooting"] = (steps, c.evaluations, rounds); break
        for K in (4, 8, 16, 32, 64, 128):
            c.evaluations = 0
            warm, _ = transient(c, x, 0, 1, max(50, 2 * K), True)
            b = Balance(c, resample(warm, 2 * K + 1), 1.0)
            if not b.solve(): continue
            S = 2 * K + 1
            X = np.fft.fft(b.x[:, o]) / S
            value = np.real(np.exp(2j * np.pi * np.outer(np.linspace(0, 1, 101), np.fft.fftfreq(S, 1 / S))) @ X)
            if np.max(np.abs(value - truth)) < 1e-3 * swing:
                found["balance"] = (K, c.evaluations, b.newton + b.krylov); break
        cost = {k: v[1] for k, v in found.items()}
        best = min(cost, key=cost.get) if cost else "neither"
        rule = "balance" if c.share() < .1 else "shooting"
        wrong += best != rule
        print(f"{name:18s} {c.share():5.2f}   {str(found.get('balance', 'none within K = 128')):32s}  {str(found.get('shooting', 'none')):36s}  {best:17s}  {rule}{'' if best == rule else '  WRONG'}", flush=True)
    print("wrong:", wrong)


def envelope():
    c = Circuit(); c.source("vdd", 1.2); c.source("g", pulse)
    inverter(c, "g", "x", 40.0)
    c.l("x", "y", .05); c.cap("y", "0", 20); c.r("y", "0", .5); c.r("y", "z", .2); c.cap("z", "0", 5)
    c.ready()
    S = 65
    for tolerance in (1e-3, 1e-6):
        for steps in (100, 40):
            row = []
            for how in ("none", "linear", "mode"):
                x = np.zeros((S, c.n)); x[:, c.names["vdd"]] = 1.2
                b = Balance(c, x, 1.0, slow=(1e-3, c.evaluate(x)[1]))
                b.solve(1e-9, 1e-9)
                history, count, h, lost = [b.x.copy()], 0, 60 / steps, 0
                for k in range(steps):
                    guess = history[-1]
                    if how != "none" and len(history) > 1: guess = 2 * history[-1] - history[-2]
                    if how == "mode" and len(history) > 2:
                        d1, d0 = history[-1] - history[-2], history[-2] - history[-3]
                        rate = np.vdot(d0, d1) / max(np.vdot(d0, d0), 1e-30)
                        guess = history[-1] + np.clip(rate, -1, 1.5) * d1
                    b = Balance(c, guess, 1.0, slow=(h, c.evaluate(history[-1])[1]))
                    lost += not b.solve(tolerance, 1e-6, linear=min(1e-3, tolerance * 10))
                    count += b.newton
                    history.append(b.x)
                row.append(count / steps)
                if lost: print(f"  {how}: {lost} slow steps not solved")
            print(f"tolerance {tolerance:g}, {steps:3d} slow steps: Newton iterations a step {row[0]:.2f} none, {row[1]:.2f} linear, {row[2]:.2f} one mode: {row[0] / min(row[1:]):.2f}x", flush=True)


{"border": border, "complex": complex_, "choose": choose, "envelope": envelope}[sys.argv[1]]()
