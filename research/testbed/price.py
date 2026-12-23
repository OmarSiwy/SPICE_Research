"""Modelled time of a run from its round log (`rounds=<file>`) and prices.json: the loop only, no set-up.

One lane a round is the plan of the core: a team shares evaluation, stamps and the vectors of a Krylov solve; two
barriers a round, two more for every product with the exact matrix, one for every sum. A factor under 1e6 products and
the sweeps of a factor in f64 stay on one core. `split` says where the time goes. More lanes: a lane belongs to one core, and the sweep walks from core to core (r5 window, section 4).
"""
import json
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
CORES = (1, 4, 16, 32, 64)
TERMS = ("evaluation", "test", "assembly", "factor", "solve", "krylov", "carry", "step", "barrier")
LANE = 13                                   # numbers a lane in the round log


class Prices:
    """prices.json; `without` sets a term to nothing, which is what bound.py asks."""

    def __init__(self, without=(), path=os.path.join(HERE, "prices.json")):
        table = json.load(open(path))
        unknown = set(without) - set(TERMS)
        if unknown:
            raise SystemExit(f"no term {unknown}; the terms: {' '.join(TERMS)}")
        on = lambda term: 0.0 if term in without else 1.0
        value = lambda name: table[name]["value"]
        self.block = value("evaluation_block")
        self.evaluation = value("evaluation") * on("evaluation")
        self.values = value("value_evaluation") * on("evaluation")
        self.test = value("test") * on("test")
        self.stamp = value("stamp") * on("assembly")
        self.pair, self.entry = value("factor_pair") * on("factor"), value("factor_entry") * on("factor")
        self.pair_dense, self.dense_from = value("factor_pair_dense") * on("factor"), table["factor_pair_dense"]["from_pairs"]
        self.solve = value("solve_entry") * on("solve")
        self.solve_large, self.large_from = value("solve_entry_large") * on("solve"), table["solve_entry_large"]["from_entries"]
        self.pair_single, self.sweep_single = value("factor_pair_single") * on("factor"), value("sweep_entry_single") * on("solve")
        self.pair_sparse, self.sweep_sparse = value("factor_pair_sparse") * on("factor"), value("sweep_entry_sparse") * on("solve")
        self.split_sweep = {k: {int(t): v for t, v in value(name).items()} for k, name in ((1, "sweep_split_single"), (2, "sweep_split_sparse"))}
        self.product, self.vector = value("product_entry") * on("krylov"), value("vector_entry") * on("krylov")
        self.form = value("form_entry") * on("assembly")
        self.converge = value("converge") * on("step")
        self.carry = value("carry_entry") * on("carry")
        self.charge = value("step_charge") * on("step")
        self.barriers = {int(k): v * on("barrier") for k, v in value("barrier").items()}
        self.line, self.flag = value("cache_line") * on("barrier"), value("flag") * on("barrier")
        self.speedup = {int(k): v for k, v in value("factor_speedup").items()}
        self.wide = table["factor_speedup"]["from_pairs"]
        self.card = table["card"]


def read_log(path):
    """Rounds of (retired, lanes); a lane is (evaluations, value evaluations, tests, stamped, pairs, factor entries, solve entries,
    sweeps, products, product entries, vector entries, reductions, the solver's kind: 0 f64, 1 dense f32, 2 sparse f32)."""
    rounds = []
    for line in open(path):
        v = [int(x) for x in line.split()]
        rounds.append((v[1], [tuple(v[2 + LANE * k: 2 + LANE * (k + 1)]) for k in range(v[0])]))
    return rounds


def evaluate(p, lane, team):
    blocks = lambda n: math.ceil(math.ceil(n / p.block) / team) * p.block
    return blocks(lane[0]) * p.evaluation + blocks(lane[1]) * p.values + (lane[2] * p.test + lane[3] * p.stamp) / team


def form(p, lane, size, team):
    """A = G + aC and the right side, from the summed stamps; then the convergence test over the unknowns."""
    return (size["entries"] * p.form + size["unknowns"] * p.converge) / team if lane[3] else 0.0


def factor(p, lane, team):
    if lane[12] == 2:
        return lane[4] * p.pair_sparse
    pair = p.pair_single if lane[12] else p.pair_dense if lane[4] >= p.dense_from else p.pair
    return (lane[4] * pair + (0 if lane[12] else lane[5] * p.entry)) / (p.speedup[team] if lane[4] >= p.wide else 1)


def sweeps(p, lane, team=1):
    """The triangular solves: one core for a factor in f64 (the core today), the best split measured for the held ones."""
    if lane[12]:
        return lane[6] * (p.sweep_sparse if lane[12] == 2 else p.sweep_single) / max(v for t, v in p.split_sweep[lane[12]].items() if t <= team)
    return lane[6] * (p.solve_large if lane[7] and lane[6] / lane[7] >= p.large_from else p.solve)


def krylov(p, lane, size, team):
    """Products with the exact matrix, vectors and sums, split over the cores as the sweep is; two barriers a product and
    two a sum (at 16 cores 2.9 us a product and 6.3 for the vectors of a direction on logic_10k; measured 2.8 and 6.4)."""
    if not lane[8]:
        return 0.0
    return (lane[9] * p.product + lane[10] * p.vector) / team + 2 * (lane[8] + lane[11]) * p.barriers[team]


def share(p, size, team):
    """What a team pays to work on one lane: two barriers, the stamps read across, the solution read back."""
    if team == 1:
        return 0.0
    return 2 * p.barriers[team] + (size["entries"] / 8 * (team - 1) / team + size["unknowns"] / 8) * p.line


def in_order(p, rounds, size, team):
    return sum(evaluate(p, lane, team) + form(p, lane, size, team) + factor(p, lane, team) + share(p, size, team) + sweeps(p, lane, team) + min(krylov(p, lane, size, 1), krylov(p, lane, size, team))
               for _, lanes in rounds for lane in lanes)


def split(p, rounds, size, attempts, cores):
    """us by term at the best team up to `cores`, for runs of one lane a round."""
    best = None
    for team in (t for t in p.barriers if t <= cores):
        out = dict.fromkeys(("evaluation", "test", "stamps", "form", "factor", "sweeps", "krylov", "team", "step"), 0.0)
        for _, lanes in rounds:
            for lane in lanes:
                blocks = lambda n: math.ceil(math.ceil(n / p.block) / team) * p.block
                out["evaluation"] += blocks(lane[0]) * p.evaluation + blocks(lane[1]) * p.values
                out["test"] += lane[2] * p.test / team
                out["stamps"] += lane[3] * p.stamp / team
                out["form"] += form(p, lane, size, team)
                out["factor"] += factor(p, lane, team)
                out["sweeps"] += sweeps(p, lane, team)
                out["krylov"] += min(krylov(p, lane, size, 1), krylov(p, lane, size, team))
                out["team"] += share(p, size, team)
        out["step"] = attempts * size["sites"] * p.charge / team
        if best is None or sum(out.values()) < sum(best.values()):
            best = {**out, "cores used": team}
    return best


def walking(p, rounds, size, cores):
    """Lanes on their own cores; a lane starts its next evaluation as soon as its own update is known."""
    hand = p.flag + size["unknowns"] / 4 * p.line
    carry = size["entries"] * p.carry
    free, known, first, front = [0.0] * cores, {}, 0, 0.0
    for retired, lanes in rounds:
        team = 1
        while team * 2 * len(lanes) <= cores:
            team *= 2
        groups = cores // team
        ready, owner = [], []
        for k, lane in enumerate(lanes):
            group = (first + k) % groups
            start = max(free[group], known.get(first + k, front))
            free[group] = start + evaluate(p, lane, team) + form(p, lane, size, team) + factor(p, lane, team) + share(p, size, team) + size["sites"] * p.charge / team
            ready.append(free[group])
            owner.append(group)
        t = 0.0
        for k, lane in enumerate(lanes):
            t = max(t + (hand if k and groups > 1 else 0), ready[k], free[owner[k]]) + sweeps(p, lane, team) + min(krylov(p, lane, size, 1), krylov(p, lane, size, team)) + carry
            free[owner[k]] = max(free[owner[k]], t)
            known[first + k] = t
        front = t
        first += retired
    return front


def modelled(p, rounds, size, attempts):
    """us of the loop at each core count, each at its best team, and with a card."""
    wide = max((len(lanes) for _, lanes in rounds), default=1) > 1
    passes = lambda team: attempts * size["sites"] * p.charge / team
    out = {}
    for cores in CORES:
        teams = [t for t in p.barriers if t <= cores]
        if wide:
            out[str(cores)] = min(walking(p, rounds, size, t) for t in teams)
        else:
            out[str(cores)] = min(in_order(p, rounds, size, t) + passes(t) for t in teams)
    if any(lane[12] for _, lanes in rounds for lane in lanes):
        out["card"] = math.nan                  # held factor and Krylov on a card: the card batch's own prices, not a sweep in series
        return out
    card, total = p.card, 0.0
    for _, lanes in rounds:
        evaluations = sum(lane[0] + lane[1] for lane in lanes)
        total += (card["launch"] + kernel(card["kernel"], evaluations)) * (p.evaluation > 0)
        total += len(lanes) * (size["entries"] + 3 * size["unknowns"]) * 8 / card["bus"]
        total += math.ceil(len(lanes) / card["host_cores"]) * max(factor(p, lane, 1 if len(lanes) > 1 else card["host_cores"]) for lane in lanes)
        total += sum(sweeps(p, lane) for lane in lanes) + (len(lanes) > 1) * len(lanes) * (size["entries"] * p.carry + p.flag)
    out["card"] = total + passes(card["host_cores"])
    return out


def kernel(table, n):
    if n <= table[0][0]:
        return table[0][1]
    for (a, x), (b, y) in zip(table, table[1:]):
        if n <= b:
            return x + (y - x) * (n - a) / (b - a)
    return table[-1][1] * n / table[-1][0]
