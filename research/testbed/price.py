"""Modelled time of a run from its round log (`rounds=<file>`) and prices.json: the loop only, no set-up.

One lane a round is the plan of the core: a team shares the evaluation, one core assembles the rest, two barriers a
round. More lanes: a lane belongs to one core, and the sweep walks from core to core (r5 window, section 4).
"""
import json
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
CORES = (1, 4, 16, 64)
TERMS = ("evaluation", "test", "assembly", "factor", "solve", "carry", "step", "barrier")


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
        self.solve = value("solve_entry") * on("solve")
        self.carry = value("carry_entry") * on("carry")
        self.charge = value("step_charge") * on("step")
        self.barriers = {int(k): v * on("barrier") for k, v in value("barrier").items()}
        self.line, self.flag = value("cache_line") * on("barrier"), value("flag") * on("barrier")
        self.speedup = {int(k): v for k, v in value("factor_speedup").items()}
        self.wide = table["factor_speedup"]["from_pairs"]
        self.card = table["card"]


def read_log(path):
    """Rounds of (retired, lanes); a lane is (evaluations, value evaluations, tests, stamped, pairs, factor entries, solve entries)."""
    rounds = []
    for line in open(path):
        v = [int(x) for x in line.split()]
        rounds.append((v[1], [tuple(v[2 + 7 * k: 9 + 7 * k]) for k in range(v[0])]))
    return rounds


def evaluate(p, lane, team):
    blocks = lambda n: math.ceil(math.ceil(n / p.block) / team) * p.block
    return blocks(lane[0]) * p.evaluation + blocks(lane[1]) * p.values + (lane[2] * p.test + lane[3] * p.stamp) / team


def factor(p, lane, team):
    return (lane[4] * p.pair + lane[5] * p.entry) / (p.speedup[team] if lane[4] >= p.wide else 1)


def share(p, size, team):
    """What a team pays to work on one lane: two barriers, the stamps read across, the solution read back."""
    if team == 1:
        return 0.0
    return 2 * p.barriers[team] + (size["entries"] / 8 * (team - 1) / team + size["unknowns"] / 8) * p.line


def in_order(p, rounds, size, team):
    return sum(evaluate(p, lane, team) + factor(p, lane, team) + share(p, size, team) + lane[6] * p.solve for _, lanes in rounds for lane in lanes)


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
            free[group] = start + evaluate(p, lane, team) + factor(p, lane, team) + share(p, size, team) + size["sites"] * p.charge / team
            ready.append(free[group])
            owner.append(group)
        t = 0.0
        for k, lane in enumerate(lanes):
            t = max(t + (hand if k and groups > 1 else 0), ready[k], free[owner[k]]) + lane[6] * p.solve + carry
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
    card, total = p.card, 0.0
    for _, lanes in rounds:
        evaluations = sum(lane[0] + lane[1] for lane in lanes)
        total += (card["launch"] + kernel(card["kernel"], evaluations)) * (p.evaluation > 0)
        total += len(lanes) * (size["entries"] + 3 * size["unknowns"]) * 8 / card["bus"]
        total += math.ceil(len(lanes) / card["host_cores"]) * max(factor(p, lane, 1 if len(lanes) > 1 else card["host_cores"]) for lane in lanes)
        total += sum(lane[6] * p.solve for lane in lanes) + (len(lanes) > 1) * len(lanes) * (size["entries"] * p.carry + p.flag)
    out["card"] = total + passes(card["host_cores"])
    return out


def kernel(table, n):
    if n <= table[0][0]:
        return table[0][1]
    for (a, x), (b, y) in zip(table, table[1:]):
        if n <= b:
            return x + (y - x) * (n - a) / (b - a)
    return table[-1][1] * n / table[-1][0]
