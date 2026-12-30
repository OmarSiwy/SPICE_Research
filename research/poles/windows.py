"""Every root of a sparse pencil A + s B by windows, a trial in Python: shift and invert at many points, a fixed number of
Arnoldi vectors each, the converged ones nearest the shift kept with the disc they fill; the next shifts where Ritz values
stand outside of all discs; the end where the roots found explain |det(A + s B)| at points of all sizes.
Use: windows.py <circuit> <sections> ...   needs numpy and scipy."""
import sys, time, numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sl, scipy.linalg as la

def ladder(n, r=100., c=1e-15, l=0.):
    """The nodes of a line behind an ideal source, the source's rows gone; with coils their currents too."""
    if l == 0:
        g = 1 / r
        d = np.full(n, 2 * g); d[-1] = g
        A = sp.diags([d, -g * np.ones(n - 1), -g * np.ones(n - 1)], [0, 1, -1]); B = c * sp.eye(n)
        k = np.arange(1, n + 1); want = -4 / (r * c) * np.sin((2 * k - 1) * np.pi / (4 * n + 2)) ** 2
        return A.tocsc(), B.tocsc(), want.astype(complex)
    # unknowns: v1..vn, i1..in; i_k from node k-1 to k
    D = sp.diags([np.ones(n), -np.ones(n - 1)], [0, 1])  # KCL: -i_k + i_{k+1}
    A = sp.bmat([[None, -D], [D.T, r * sp.eye(n)]]); B = sp.bmat([[c * sp.eye(n), None], [None, l * sp.eye(n)]])
    k = np.arange(1, n + 1); m = 4 * np.sin((2 * k - 1) * np.pi / (4 * n + 2)) ** 2
    root = np.sqrt((r / l) ** 2 / 4 - m / (l * c) + 0j)
    return A.tocsc(), B.tocsc(), np.concatenate([-r / l / 2 + root, -r / l / 2 - root])

def cells(m):
    """Equal cells of two nodes on a rail behind 10 ohm."""
    n = 1 + 2 * m; A = sp.lil_matrix((n, n)); B = sp.lil_matrix((n, n))
    def two(M, i, j, v):
        for p, q, w in ((i, i, v), (j, j, v), (i, j, -v), (j, i, -v)):
            if p >= 0 and q >= 0: M[p, q] += w
    two(A, 0, -1, .1); two(B, 0, -1, 1e-14)
    for k in range(m):
        a, b = 1 + 2 * k, 2 + 2 * k
        two(A, 0, a, 1e-3); two(B, a, -1, 1e-15); two(A, a, b, 5e-4); two(B, b, -1, 2e-15); two(B, b, 0, 1e-16)
    A = A.tocsc(); B = B.tocsc()
    return A, B, (-la.eigvals(A.toarray(), B.toarray()) if n < 1500 else None)

def noisy(n, seed, spread=8, active=True):
    """A random network: a tree of resistors and more, capacitors to ground and across, transconductances; values over `spread` decades."""
    rng = np.random.default_rng(seed); A = sp.lil_matrix((n, n)); B = sp.lil_matrix((n, n))
    def two(M, i, j, v):
        for p, q, w in ((i, i, v), (j, j, v), (i, j, -v), (j, i, -v)):
            if p >= 0 and q >= 0: M[p, q] += w
    for i in range(n):
        two(A, i, int(rng.integers(max(-1, i - 6), i)) if i else -1, 10 ** rng.uniform(-3 - spread / 4, -3 + spread / 4))
        if rng.random() < .85: two(B, i, -1, 10 ** rng.uniform(-13 - spread / 4, -13 + spread / 4))
        if i > 5 and rng.random() < .3: two(B, i, int(rng.integers(i - 5, i)), 10 ** rng.uniform(-14 - spread / 4, -14 + spread / 4))
        if active and i > 9 and rng.random() < .4:
            g = 10 ** rng.uniform(-3, -2); p, q = rng.integers(i - 9, i, 2)
            A[i, p] += g; A[i, q] -= g
    return A.tocsc(), B.tocsc(), None

class Pencil:
    def __init__(self, A, B):
        c = np.asarray(abs(B).sum(0)).ravel(); a = np.asarray(abs(A).sum(0)).ravel()
        rate = abs(A).sum() / abs(B).sum(); c = 1 / np.sqrt(np.where(c > 0, c, a / rate))
        r = np.asarray(abs(B).sum(1)).ravel(); a = np.asarray(abs(A).sum(1)).ravel(); r = sp.diags(1 / np.sqrt(np.where(r > 0, r, a / rate)))
        A = r @ A; B = r @ B; self.size = abs(A @ sp.diags(c)).tocsc()
        self.A = (A @ sp.diags(c)).tocsc(); self.B = (B @ sp.diags(c)).tocsc(); self.n = A.shape[0]; self.factors = 0; self.solves = 0; self.orth = 0
    def lu(self, s):
        self.factors += 1
        return sl.splu((self.A + s * self.B).astype(complex if isinstance(s, complex) else float).tocsc())
    def logdet(self, s):
        return np.log(abs(self.lu(complex(s)).U.diagonal())).sum()
    def window(self, s, K, rng, line=1e-9):
        """The roots nearest `s` that stand, the radius of the disc they fill, and the Ritz values beyond."""
        s = float(s.real) if s.imag == 0 else complex(s)
        lu = self.lu(s); kind = complex if isinstance(s, complex) else float; K = min(K, self.n)
        V = np.zeros((self.n, K + 1), kind); H = np.zeros((K + 1, K), kind)
        v = rng.standard_normal(self.n).astype(kind)
        for _ in range(2): v = lu.solve(self.B @ v); v /= np.linalg.norm(v)
        V[:, 0] = v; size = K
        for j in range(K):
            w = lu.solve(self.B @ V[:, j]); before = np.linalg.norm(w); self.solves += 1
            for _ in range(2): h = V[:, :j + 1].conj().T @ w; w -= V[:, :j + 1] @ h; H[:j + 1, j] += h
            self.orth += 8 * self.n * (j + 1) * (4 if kind is complex else 1)
            left = np.linalg.norm(w)
            if left <= 1e-14 * before: size = j + 1; break
            H[j + 1, j] = left; V[:, j + 1] = w / left
        closed = size < K or K == self.n
        mu, L, Y = la.eig(H[:size, :size], left=True, check_finite=False); order = np.argsort(-abs(mu)); mu = mu[order]; Y = Y[:, order]; L = L[:, order]
        left = np.zeros(size) if closed else abs(H[size, size - 1]) * abs(Y[-1])
        with np.errstate(all="ignore"):
            roots = s - 1 / mu; off = abs(1 / mu); bend = 1 / abs((L.conj() * Y).sum(0))
            # What a value may be off by: its residual, and rounding as often as it is sensitive.
            error = (left * np.minimum(bend, 1e3) + 20 * np.finfo(float).eps * bend * abs(mu[0])) * off ** 2
            # And what the last bit of every conductance is worth to it, by its own vector: no shift can know it better.
            X = V[:, :size] @ Y; floor = 2.2e-16 * bend * np.linalg.norm(self.size @ abs(X), axis=0) / np.linalg.norm(self.B @ X, axis=0)
            error = error + floor
        good = error <= np.maximum(line * abs(roots), 3 * floor); far = off > 1e6 * off[0]; good &= ~far
        first = size if good.all() else int(np.argmin(good))
        # The disc ends at the last that stands: a Ritz value beyond may stand for a root this side of it.
        radius = np.inf if first == size and closed else off[first - 1] + .01 * (off[min(first, size - 1)] - off[first - 1]) if first else 0
        if kind is complex: radius = min(radius, s.imag)
        near = roots[:first]; error = error[:first]; inside = off[:first] <= radius; near = near[inside]; error = error[inside]
        if kind is float: near = np.where(abs(near.imag) <= error, near.real, near)
        return near, error, radius, roots[first:]

def dense(P, radii):
    """Every root by LAPACK, a decade at a time: the oracle of the small ones."""
    A, B = P.A.toarray(), P.B.toarray(); out = []
    for lo, hi in zip(radii[:-1], radii[1:]):
        s = -np.sqrt(lo * hi) * 1.0371; mu = la.eigvals(np.linalg.solve(A + s * B, B))
        with np.errstate(all="ignore"): r = s - 1 / mu
        out.append(r[(abs(r) > lo) & (abs(r) <= hi)])
    return np.concatenate(out)

def explained(z, values, weight):
    """log |product of (z - value)|, a pair's lower half with its upper."""
    both = np.concatenate([values, values[values.imag > 0].conj()]); n = np.concatenate([weight, weight[values.imag > 0]])
    return (n * np.log(np.maximum(abs(np.asarray(z)[:, None] - both), 1e-300))).sum(1)

def place(z, discs):
    """How far `z` lies outside of every disc, and how large a disc around it may turn out: as its neighbours, larger the farther they are."""
    c, r = discs; d = abs(z - c); return (d - r).min(), np.maximum(r, .5 * d).min()

def every(P, K, W=16, show=False, same=1e-7, rounds_max=60):
    """Every root, as often as it stands."""
    rng = np.random.default_rng(5); rate = abs(P.A).sum() / abs(P.B).sum(); D = 14
    # |det| on half circles of all sizes: its growth from one to the next is the number of roots inside.
    turn = np.exp(1j * np.pi * (np.arange(4) + .5) / 4); radii = rate * 10. ** np.arange(-D, D + 1); points = (radii[:, None] * turn).ravel()
    dets = np.array([P.logdet(z) for z in points]); growth = lambda x: np.diff(x.reshape(-1, 4).mean(1)) / np.log(10)
    inside = growth(dets); total = int(round(inside[-3]))
    if show: print("  inside", " ".join(f"{x:.2f}" for x in inside), "total", total)
    discs = []; raw = []; seen = {}; windows = 0; idle = 0; sure = {}
    grown = np.interp(np.linspace(0, total, W + 2)[1:-1], np.maximum.accumulate(inside), np.arange(len(inside)) + .5)
    hints = []; picks = [(complex(-rate * 10. ** (x - D)), .25 * rate * 10. ** (x - D)) for x in np.unique(np.round(grown, 1))]
    for turn_ in range(rounds_max):
        for z, r in picks:
            s = z + 1e-3 * r * (rng.standard_normal() + (1j * rng.standard_normal() if z.imag else 0)); close = r <= 1e-5 * abs(z)
            near, error, radius, beyond = P.window(s, K, rng, 1e-3 if close else 1e-9)
            if close and radius > r: radius = r; keep = abs(near - s) <= r; near = near[keep]; error = error[keep]
            raw += [(q, e, windows) for q, e in zip(near, error) if q.imag >= 0]; windows += 1
            if radius == 0 and len(beyond): radius = .5 * abs(beyond[0] - s)  # nothing stands yet: the next goes nearer
            if radius > 0: discs += [(s, radius)] + ([(s.conjugate(), radius)] if s.imag else [])
            if show > 1: print(f"     z {z:.10g} r {r:.3g} s {s:.10g} radius {radius:.3g} roots {len(near)} beyond", [f"{q:.8g}" for q in beyond[:3]])
            hints += [q for q in beyond if q.imag >= 0 and np.isfinite(q)]
        # The best known first; another within both their errors is the same, unless one window saw both.
        raw.sort(key=lambda t: t[1] / abs(t[0])); values = np.zeros(0, complex); errors = np.zeros(0); of = np.zeros(0, int)
        for z, e, w in raw:
            if not ((abs(values - z) <= 3 * (errors + e) + 1e-12 * abs(z)) & (of != w)).any(): values = np.append(values, z); errors = np.append(errors, e); of = np.append(of, w)
        # Those within `same` of each other are a group: counted as often as seen, or by the determinant.
        order = np.lexsort((values.imag, values.real)); values = values[order]; errors = errors[order]; group = np.arange(len(values))
        for i, z in enumerate(values):
            close = np.flatnonzero(abs(values - z) <= np.maximum(same * abs(z), 10 * np.maximum(errors, errors[i]))); m = group[close].min(); group[np.isin(group, group[close])] = m
        _, group = np.unique(group, return_inverse=True); size = np.bincount(group); G = len(size)
        center = np.bincount(group, values.real) / size + 1j * np.bincount(group, values.imag) / size
        extent = np.zeros(G); np.maximum.at(extent, group, abs(values - center[group]))
        # Counted from a sixth of the way to its neighbour: what stands farther then weighs less than its own.
        gap = np.array([np.where(group == g, np.inf, abs(values - center[g])).min() if G > 1 else np.inf for g in range(G)])
        r1 = np.maximum(np.minimum(gap / 6, 3 * same * abs(center)), extent); np.maximum.at(r1, group, 3 * errors)
        while True:
            count = np.array([sure.get((complex(c), r), s) for c, r, s in zip(center, r1, size)], float)
            rest = dets - explained(points, values, count[group] / size[group]); born = np.diff(np.concatenate([[0], growth(rest)]))
            number = int(round(((count / size)[group] * (1 + (values.imag > 0))).sum()))
            if show: print(f"  round {turn_ + 1}: windows {windows}, {len(values)} values, {G} groups, {len(sure)} counted, {number} of {total}, unexplained {np.ptp(rest):.3g}, decades", [int(j) for j in np.flatnonzero(abs(born) > .1)])
            done = number == total and np.ptp(rest) < 1e-3
            if done: break
            open_ = np.append(abs(born) > .1, False); open_[:-1] |= open_[1:]  # a root near a ring's end is born in the next
            def missing(z): j = int(np.floor(np.log10(abs(z) / rate) + D)) if abs(z) > 0 else -1; return 0 <= j < len(open_) and open_[j]
            picks = []; c = np.array([d[0] for d in discs]); r = np.array([d[1] for d in discs])
            hints = [z for z in hints if place(z, (c, r))[0] > 1e-6 * abs(z)]; pool = [z for z in hints if missing(z)]
            while len(picks) < W:
                # Where a disc as large as its neighbours' would just touch them.
                scored = [(abs(np.log(gap / (.9 * R))), i, R) for i, z in enumerate(pool) for gap, R in [place(z, (c, r))] if gap > 1e-6 * abs(z)]
                if not scored: break
                _, i, R = min(scored); z = pool[i]
                if abs(z.imag) < .5 * R and place(complex(z.real), (c, r))[0] > 0: z = complex(z.real)
                elif z.imag: R = min(R, z.imag)
                picks.append((z, R)); add = [z, z.conjugate()] if z.imag else [z]; c = np.append(c, add); r = np.append(r, [.9 * R] * len(add))
            if picks: break
            # No hint is left there: the determinant counts the groups of those decades.
            asked = [g for g in range(G) if (complex(center[g]), r1[g]) not in sure and missing(center[g])]
            if asked:
                rise = {g: P.logdet(complex(center[g]) + 3j * r1[g]) - P.logdet(complex(center[g]) + 1j * r1[g]) for g in asked}
                own_ = {g: (explained([center[g] + 3j * r1[g]], values[group == g], np.ones(size[g])) - explained([center[g] + 1j * r1[g]], values[group == g], np.ones(size[g])))[0] / size[g] for g in asked}
                for _ in range(40):
                    w = count[group] / size[group]; z = center[asked]; r = r1[asked]
                    left = np.array([rise[g] for g in asked]) - explained(z + 3j * r, values, w) + explained(z + 1j * r, values, w)
                    count[asked] = np.maximum(count[asked] + left / np.array([own_[g] for g in asked]), 0)
                broken = [g for g in asked if abs(count[g] - round(count[g])) > .1]
                if show: print("     counted", len(asked), "not whole", len(broken))
                for g in asked:
                    if g not in broken: sure[complex(center[g]), r1[g]] = round(count[g])
                picks = [(complex(center[g]), r1[g]) for g in broken[:W]]
                if picks: break
                continue
            idle += 1
            for j in np.argsort(-abs(born))[:W]:
                if abs(born[j]) < .1: break
                z = points.reshape(-1, 4)[j][int(np.argmin(rest.reshape(-1, 4)[j]))] * 10 ** rng.uniform(-.5, .5); 
                if abs(z.imag) < .5 * abs(z): z = complex(np.copysign(abs(z), z.real))
                picks.append((z, .1 * abs(z)))
            break
        if done or idle > 6: break
    final = []
    for g in range(G):
        members = np.flatnonzero(group == g); members = members[np.argsort(errors[members])]
        final += [values[members[k % len(members)]] for k in range(int(round(count[g])))]
    return np.array(final), total, turn_ + 1, windows, done

if __name__ == '__main__':
    kind = sys.argv[1]; n = int(sys.argv[2]); K = int(sys.argv[3]); show = int(sys.argv[4]) if len(sys.argv) > 4 else 0
    def real(which):
        import pencils, os
        big, lone = pencils.blocks(*pencils.load(os.environ["PENCILS"] + "/" + kind + ".txt")[which]); return (*max(big, key=lambda t: t[0].shape[0]), None)
    A, B, want = {'rc': lambda: ladder(n), 'lc': lambda: ladder(n, 1e-3, 1e-12, 1e-9), 'cells': lambda: cells(n), 'noisy': lambda: noisy(n, 1), 'wide': lambda: noisy(n, 1, 16)}.get(kind, lambda: real(n))()
    P = Pencil(A, B); t = time.perf_counter()
    found, total, rounds, windows, done = every(P, K, show=show)
    full = np.concatenate([found, found[found.imag > 0].conj()])
    if show and want is None:
        want = dense(P, abs(A).sum() / abs(B).sum() * 10. ** np.arange(-12, 9))
        for w in sorted(want, key=abs):
            d = abs(full - w).min() / abs(w)
            if d > 1e-6: print("    lost", w, d, "others", np.sort(abs(want - w) / abs(w))[1:4])
    print(f"{kind} {n} K {K}: {'WHOLE' if done else 'SHORT'} found {len(full)} of {total}, {rounds} rounds, {windows} windows, {P.factors} factors, {P.solves} solves, {P.orth / P.n**2:.0f} n^2 flops, {time.perf_counter() - t:.2f} s")
    if want is None and P.n <= 600: want = dense(P, abs(A).sum() / abs(B).sum() * 10. ** np.arange(-12, 9))
    if want is not None and len(full):
        left = list(want); worst = 0
        from scipy.spatial import cKDTree
        d = np.array([min(abs(w - full)) / abs(w) for w in want]); print("  worst root by its nearest", d.max(), "lost by 1e-6:", (d > 1e-6).sum(), "want", len(want))
