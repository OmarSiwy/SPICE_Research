"""Ways to size a circuit, each a generator: it yields a list of points (rows of shares, 0 to 1 a size, logarithmic) and is sent what
they measure. Whoever drives it counts rounds and runs. Sizes go by factors, so a share is of the logarithm of a range.
"""
import math
import numpy as np
import scipy.linalg
import scipy.optimize
import scipy.spatial.distance as distance


def sizes(problem, shares):
    return problem.least * (problem.most / problem.least) ** np.clip(shares, 0, 1)


def shares(problem, at):
    return np.log(at / problem.least) / np.log(problem.most / problem.least)


def spread(n, count, shift=0.5):
    """`spreadOver` of climb.zig without its first point; another `shift` than its half is another spread, as even."""
    root = 2.0
    for _ in range(50):
        root = (1 + root) ** (1 / (n + 1))
    return np.array([[(shift + at * root ** -(j + 1)) % 1 for j in range(n)] for at in range(1, count + 1)])


# ---- climb: src/text/control/climb.zig ----

class Way:
    """Moves in the logarithm of a size, as `Range.moved` does; `tries` lengths of step a round."""

    def __init__(self, problem, at, values, relin, relout, tries):
        self.p, self.relin, self.relout, self.tries = problem, relin, relout, tries
        self.low, self.high = np.log(problem.least), np.log(problem.most)
        n, m = len(self.low), len(problem.goal)
        self.at, self.values, self.score = np.log(at), values, float(problem.score(values))
        self.misses, self.slopes, self.bends = np.zeros(m), np.zeros((m, n)), np.zeros((m, n, n))
        self.next, self.damping, self.length, self.first = [self.at.copy()], 1e-2, math.inf, True
        self.dampings = [self.damping]
        self.stop = "nowhere" if not math.isfinite(self.score) else None

    def ask(self):
        points, self.beside = [], []
        for x in self.next:
            beside = np.where(np.exp(x + 1e-3) <= self.p.most, x + 1e-3, x - 1e-3)
            self.beside.append(beside)
            points.append(x)
            for j in range(len(x)):
                points.append(np.where(np.arange(len(x)) == j, beside, x))
        return np.exp(np.array(points))

    def told(self, values):
        n = len(self.at)
        blocks = values.reshape(len(self.next), n + 1, -1)
        scores = self.p.score(blocks[:, 0])
        # Every try with a value teaches the bends; the best of them is the step.
        order = np.argsort(-scores)
        best = None
        for k in order:
            if not math.isfinite(scores[k]):
                continue
            there = self.p.misses(blocks[k, 0])
            by = self.beside[k] - self.next[k]
            diagonal = np.einsum("ijj->ij", self.bends)
            tilts = (self.p.misses(blocks[k, 1:]).T - there[:, None]) / by - diagonal * by / 2
            tilts = np.where(np.isfinite(tilts), tilts, 0)
            if not self.first:
                self.bend(self.next[k] - self.at, tilts)
            best = (k, there, tilts)
        k = int(np.argmin(scores))
        better = self.first or scores[k] < self.score
        if better and best is not None:
            if not self.first and not scores[k] < self.score * (1 - self.relout):
                self.stop = "settled"
            self.score, self.at, self.values = float(scores[k]), self.next[k], blocks[k, 0]
            _, self.misses, self.slopes = best
            self.damping = self.dampings[k] * 0.1
        else:
            self.damping = max(self.dampings) * 10
        self.first = False
        if self.length < self.relin:
            self.stop = "settled"
        if self.stop is None:
            self.next, self.dampings = [], []
            for i in range(self.tries):
                damping = self.damping * 30.0 ** i
                move = self.step(damping)
                if all(np.abs(self.at + move - x).max() > 1e-12 for x in self.next):
                    self.next.append(self.at + move)
                    self.dampings.append(damping)
            self.length = max(np.abs(x - self.at).max() for x in self.next)
            if self.length == 0:
                self.stop = "settled"
        if self.score < 1e-6:
            self.stop = "met"

    def bend(self, by, tilts):
        length = by @ by
        if length == 0:
            return
        off = tilts - self.slopes - self.bends @ by
        along = off @ by
        outer = np.einsum("ij,k->ijk", off, by)
        self.bends += (outer + outer.transpose(0, 2, 1) - along[:, None, None] / length * np.outer(by, by)) / length

    def foretold(self, by, damping):
        turn = self.bends @ by
        there = self.misses + (self.slopes + turn / 2) @ by
        price = damping * (self.slopes ** 2).sum(0)
        return there, self.slopes + turn, (np.maximum(there, 0) ** 2).sum() + price @ by ** 2

    def step(self, damping):
        low, high = self.low - self.at, self.high - self.at
        by = np.zeros(len(self.at))
        there, tilts, score = self.foretold(by, damping)
        price = damping * (self.slopes ** 2).sum(0)
        for _ in range(100):
            counts = there > 0
            pull = -price * by - tilts[counts].T @ there[counts]
            held = ((pull < 0) & (by <= low)) | ((pull > 0) & (by >= high))
            base = np.diag(price) + tilts[counts].T @ tilts[counts]
            for bent in (1, 0):
                a = base + bent * np.einsum("i,ijk->jk", there[counts], self.bends[counts])
                held_now = held | (np.diag(a) == 0)
                free = ~held_now
                try:
                    factor = scipy.linalg.cho_factor(a[np.ix_(free, free)])
                except np.linalg.LinAlgError:
                    continue
                move = np.zeros(len(by))
                move[free] = scipy.linalg.cho_solve(factor, pull[free])
                break
            else:
                break
            share, lower = 1.0, None
            while share > 1e-6:
                trial = np.clip(by + share * move, low, high)
                found = self.foretold(trial, damping)
                if found[2] < score:
                    lower = found
                    break
                share /= 2
            if lower is None:
                break
            last = not lower[2] < score * (1 - 1e-9)
            by, (there, tilts, score) = trial, lower
            if last:
                break
        return by


def climb(problem, guess, seed, tries=1, starts=4, relin=1e-5, relout=1e-6, shift=0.5):
    n = len(problem.least)
    first = np.concatenate([[shares(problem, guess)], spread(n, 8 * n, shift)])
    values = yield first
    order = [0] + [1 + i for i in np.argsort(problem.score(values[1:]), kind="stable")]
    ways = [Way(problem, sizes(problem, first[i]), values[i], relin, relout, tries) for i in order[:starts]]
    generation, ended, patience = 1, math.inf, math.inf
    while True:
        going = [w for w in ways if w.stop is None]
        if not going or any(w.stop == "met" for w in ways):
            return
        asked = [w.ask() for w in going]
        values = yield np.concatenate([shares(problem, a) for a in asked])
        generation += 1
        for way, a in zip(going, asked):
            way.told(values[:len(a)])
            values = values[len(a):]
            if way.stop:
                ended, patience = min(ended, way.score), min(patience, 2 * generation)
        if generation >= patience:
            for way in going:
                if way.stop is None and way.score >= ended:
                    way.stop = "itropt"


# ---- surface: a model of every measure ----

class Model:
    """Cubic radial functions and a plane through `values` at `at`; a little smoothing where asked."""

    def __init__(self, at, values):
        self.at = at
        m, n = at.shape
        a = np.zeros((m + n + 1, m + n + 1))
        a[:m, :m] = distance.cdist(at, at) ** 3
        a[:m, m], a[:m, m + 1:] = 1, at
        a[m:, :m] = a[:m, m:].T
        a[:m, :m] += 1e-10 * np.eye(m)
        self.mean, self.width = values.mean(0), values.std(0) + 1e-300
        right = np.zeros((m + n + 1, values.shape[1]))
        right[:m] = (values - self.mean) / self.width
        self.weights = np.linalg.lstsq(a, right, rcond=1e-14)[0] if m <= n + 1 else scipy.linalg.solve(a, right, assume_a="sym", check_finite=False)

    def __call__(self, x):
        off = x - self.at
        r = np.sqrt((off ** 2).sum(1))
        m = len(r)
        values = r ** 3 @ self.weights[:m] + self.weights[m] + x @ self.weights[m + 1:]
        slopes = (3 * r[:, None] * off).T @ self.weights[:m] + self.weights[m + 1:]
        return self.mean + values * self.width, (slopes * self.width).T

    def bends(self, x):
        """The second slopes, measure by size by size."""
        off = x - self.at
        r = np.sqrt((off ** 2).sum(1)) + 1e-9
        w = self.weights[:len(r)] * self.width
        return 3 * (np.einsum("k,ki,jl->ijl", r, w, np.eye(len(x))) + np.einsum("ki,kj,kl,k->ijl", w, off, off, 1 / r))


def surface(problem, guess, seed, width, ends=False):
    """`ends`: once two rounds together take under a fifth off the score, one `Way` goes on from the best point, a point and its slopes a
    round, with the bends that the model has there."""
    rng = np.random.default_rng(seed)
    n = len(problem.least)
    # Measures that go by factors are modelled by their logarithm: bandwidth, noise, current.
    by_factor = np.array(([False, True, False, True, True] + [False] * len(problem.rooms)) * len(problem.corners))
    to = lambda v: np.where(by_factor, np.log(np.where(by_factor, np.maximum(v, 1e-300), 1)), v)
    unit = problem.weight * problem.side / np.abs(problem.goal)

    def least(model, start, center, radius):
        """The least score of the model in the box of `radius` round `center`."""
        low, high = np.clip(center - radius, 0, 1), np.clip(center + radius, 0, 1)
        high = np.maximum(high, low + 1e-9)

        def misses(x):
            t, slopes = model(x)
            with np.errstate(over="ignore"):
                back = np.where(by_factor, np.exp(np.where(by_factor, np.minimum(t, 100), 0)), t)
            miss = unit * (back - problem.goal)
            slope = (unit * np.where(by_factor, back, 1))[:, None] * slopes
            return np.maximum(miss, 0), np.where((miss > 0)[:, None], slope, 0)
        found = scipy.optimize.least_squares(lambda x: misses(x)[0], np.clip(start, low + 1e-12, high - 1e-12), lambda x: misses(x)[1], bounds=(low, high), max_nfev=40)
        return found.x

    points = np.concatenate([[shares(problem, guess)], spread(n, max(width, 2 * n + 2) - 1)])
    values = yield points
    radius = 0.4
    known = 1500
    track = []
    while True:
        scores = problem.score(values)
        track.append(scores[np.isfinite(scores)].min())
        if ends and (track[-1] < 1e-6 or len(track) > 3 and track[-1] > 0.8 * track[-3]):
            break
        fine = np.flatnonzero(np.isfinite(scores))
        order = fine[np.argsort(scores[fine])]
        best = points[order[0]]
        # The nearest points to the best say how it is there.
        near = fine[np.argsort(((points[fine] - best) ** 2).sum(1))][:known]
        batch = []
        models = {}
        tops = [points[i] for i in order[:4]]
        for k in range(width // 2):
            if k % 4 == 0:
                part = near if k == 0 else rng.permutation(near)[:max(n + 2, int(0.8 * len(near)))]
                model = Model(points[part], to(values[part]))
            around = tops[0] if k < width // 4 else tops[rng.integers(len(tops))]
            wide = radius * [1, 0.25, 0.05, 3][k % 4]
            start = around + (0 if k < 4 else 0.5 * wide * rng.uniform(-1, 1, n))
            batch.append(least(model, start, around, wide))
        aim = batch[0]
        # The other half says how the measures are round the point aimed at.
        for k in range(width - len(batch)):
            wide = radius * [0.5, 0.1][k % 2]
            batch.append(np.clip(aim + wide * rng.uniform(-1, 1, n), 0, 1))
        kept = []
        for x in batch:
            others = np.concatenate([points, np.array(kept).reshape(-1, n)])
            if ((others - x) ** 2).sum(1).min() < 1e-14:
                x = np.clip(x + 0.02 * radius * rng.uniform(-1, 1, n), 0, 1)
            kept.append(x)
        batch = np.array(kept)
        found = yield batch
        before = scores[order[0]]
        points, values = np.concatenate([points, batch]), np.concatenate([values, found])
        after = np.nanmin(np.where(np.isfinite(problem.score(found)), problem.score(found), np.inf))
        radius = min(radius * 1.5, 0.5) if after < 0.9 * before else max(radius * 0.5, 1e-4) if after > 0.99 * before else radius
        if radius <= 1e-4:
            radius = 0.4
    if track[-1] < 1e-6:
        return
    fine = np.flatnonzero(np.isfinite(scores))
    best = fine[np.argmin(scores[fine])]
    near = fine[np.argsort(((points[fine] - points[best]) ** 2).sum(1))][:known]
    model = Model(points[near], to(values[near]))
    way = Way(problem, sizes(problem, points[best]), values[best], 1e-5, 1e-6, 1)
    t, slopes = model(points[best])
    factor = np.where(by_factor, np.exp(np.where(by_factor, t, 0)), 1)
    bends = (unit * factor)[:, None, None] * (model.bends(points[best]) + by_factor[:, None, None] * np.einsum("ij,ik->ijk", slopes, slopes))
    span = way.high - way.low
    way.bends = bends / np.outer(span, span)
    while way.stop is None:
        asked = way.ask()
        way.told((yield shares(problem, asked)))


# ---- cma ----

def cma(problem, guess, seed, width):
    """N. Hansen's tutorial form (arXiv 1604.00772), with its default weights and rates for `width` draws."""
    rng = np.random.default_rng(seed)
    n = len(problem.least)
    parents = width // 2
    weights = np.log(parents + 0.5) - np.log(np.arange(1, parents + 1))
    weights /= weights.sum()
    mass = 1 / (weights ** 2).sum()
    cc, cs = (4 + mass / n) / (n + 4 + 2 * mass / n), (mass + 2) / (n + mass + 5)
    c1 = 2 / ((n + 1.3) ** 2 + mass)
    cm = min(1 - c1, 2 * (mass - 2 + 1 / mass) / ((n + 2) ** 2 + mass))
    slow = 1 + 2 * max(0, math.sqrt((mass - 1) / (n + 1)) - 1) + cs
    usual = math.sqrt(n) * (1 - 1 / (4 * n) + 1 / (21 * n * n))
    mean, sigma, c, pc, ps = shares(problem, guess), 0.25, np.eye(n), np.zeros(n), np.zeros(n)
    count = 0
    while True:
        count += 1
        values_, axes = np.linalg.eigh((c + c.T) / 2)
        root = np.sqrt(np.maximum(values_, 1e-20))
        y = rng.standard_normal((width, n)) * root @ axes.T
        x = mean + sigma * y
        inside = np.clip(x, 0, 1)
        found = yield inside
        score = problem.score(found)
        score = np.where(np.isfinite(score), score, 1e6) + ((x - inside) ** 2).sum(1) * 10
        y = y[np.argsort(score)[:parents]]
        step = weights @ y
        mean = mean + sigma * step
        ps = (1 - cs) * ps + math.sqrt(cs * (2 - cs) * mass) * (axes / root @ axes.T @ step)
        on = np.linalg.norm(ps) / math.sqrt(1 - (1 - cs) ** (2 * count)) < (1.4 + 2 / (n + 1)) * usual
        pc = (1 - cc) * pc + on * math.sqrt(cc * (2 - cc) * mass) * step
        c = (1 - c1 - cm) * c + c1 * (np.outer(pc, pc) + (not on) * cc * (2 - cc) * c) + cm * (y.T * weights) @ y
        sigma *= math.exp(min(1, cs / slow * (np.linalg.norm(ps) / usual - 1)))


# ---- bo ----

def bo(problem, guess, seed, width):
    """TuRBO's form with one region (Eriksson and others, NeurIPS 2019): a Gaussian process of the logarithm of the score alone."""
    rng = np.random.default_rng(seed)
    n = len(problem.least)
    points = np.concatenate([[shares(problem, guess)], spread(n, max(width, 2 * n) - 1)])
    values = yield points
    y = np.log(np.minimum(problem.score(values), 1e4) + 1e-4)
    side, good, bad = 0.8, 0, 0
    theta = np.concatenate([np.full(n, math.log(0.5)), [math.log(1e-3)]])
    while True:
        near = np.argsort(((points - points[np.argmin(y)]) ** 2).sum(1))[:400]
        at, right = points[near], y[near]
        mean, dev = right.mean(), right.std() + 1e-9
        z = (right - mean) / dev

        def kernel(a, b, length):
            r = math.sqrt(5) * distance.cdist(a / length, b / length)
            return (1 + r + r * r / 3) * np.exp(-r)

        def cost(t):
            k = kernel(at, at, np.exp(t[:-1])) + (math.exp(t[-1]) + 1e-8) * np.eye(len(at))
            try:
                low = np.linalg.cholesky(k)
            except np.linalg.LinAlgError:
                return 1e10
            half = scipy.linalg.solve_triangular(low, z, lower=True)
            variance = half @ half / len(z)
            return 0.5 * len(z) * math.log(variance) + np.log(np.diag(low)).sum()
        # Lengths by a few rounds of coordinate trials: no gradient is worth its code here.
        found = cost(theta)
        for _ in range(2):
            for j in range(n + 1):
                for move in (0.5, -0.5):
                    trial = theta.copy()
                    trial[j] = np.clip(trial[j] + move, math.log(0.005) if j < n else math.log(1e-8), math.log(4.0) if j < n else math.log(0.1))
                    other = cost(trial)
                    if other < found:
                        theta, found = trial, other
        length = np.exp(theta[:-1])
        best = points[np.argmin(y)]
        box = side * length / np.exp(np.log(length).mean())
        candidates = np.clip(best + box / 2 * rng.uniform(-1, 1, (1000, n)), 0, 1)
        keep = rng.uniform(size=candidates.shape) < min(1, 20 / n)
        keep[np.arange(len(keep)), rng.integers(n, size=len(keep))] = True
        candidates = np.where(keep, candidates, best)
        k = kernel(at, at, length) + (math.exp(theta[-1]) + 1e-8) * np.eye(len(at))
        factor = scipy.linalg.cho_factor(k, lower=True)
        cross = kernel(candidates, at, length)
        middle = cross @ scipy.linalg.cho_solve(factor, z)
        cover = kernel(candidates, candidates, length) - cross @ scipy.linalg.cho_solve(factor, cross.T)
        root = np.linalg.cholesky(cover + 1e-6 * np.eye(len(candidates)))
        draws = middle[:, None] + root @ rng.standard_normal((len(candidates), width))
        batch = candidates[np.unique(np.argmin(draws, 0))]
        while len(batch) < width:
            batch = np.concatenate([batch, candidates[rng.integers(len(candidates), size=width - len(batch))]])
        found = yield batch
        new = np.log(np.minimum(problem.score(found), 1e4) + 1e-4)
        if new.min() < y.min() - 1e-3 * abs(y.min()):
            good, bad = good + 1, 0
        else:
            good, bad = 0, bad + 1
        if good >= 3:
            side, good = min(1.6, 2 * side), 0
        elif bad >= max(2, math.ceil(n / width)):
            side, bad = side / 2, 0
        points, y = np.concatenate([points, batch]), np.concatenate([y, new])
        if side < 0.5 ** 9:
            side = 0.8
