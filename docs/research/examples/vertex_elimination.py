"""Shows: a device body as a hash-consed graph, its partial derivatives by eliminating
vertices of the linearised graph in greedy Markowitz order (K3), against forward lanes
(three partials carried through every operation): same values, fewer multiplications.
A select's edge is `c ? w : 0`, so a dead arm never reaches a sum.
Topic: ../10-device-evaluation.md
Source: r5/evaluation dag.py, model.py (`markowitz`), cut to a smoothed MOS body
Run: python3 vertex_elimination.py
"""
import heapq
import math
import random

class Graph:
    """Nodes in creation order, which is a topological order."""
    def __init__(self):
        self.op, self.args, self.memo = [], [], {}

    def make(self, op, *args):
        if op in ("add", "mul"):
            args = tuple(sorted(args))
        key = (op, *args)
        if key not in self.memo: self.memo[key] = len(self.op); self.op.append(op); self.args.append(args)
        return self.memo[key]

    def constant(self, value): return self.make("const", float(value))

    def add(self, a, b):
        zero = self.constant(0)
        return b if a == zero else a if b == zero else self.make("add", a, b)

    def mul(self, a, b):
        zero, one = self.constant(0), self.constant(1)
        if zero in (a, b): return zero
        return b if a == one else a if b == one else self.make("mul", a, b)

    def partials(self, node):
        """The local derivative toward each operand, itself a node."""
        op, args = self.op[node], self.args[node]
        zero, one = self.constant(0), self.constant(1)
        if op == "add": return [(a, one) for a in args]
        if op == "mul": return [(args[0], args[1]), (args[1], args[0])]
        if op == "rcp": return [(args[0], self.mul(self.constant(-1), self.mul(node, node)))]
        if op in ("exp", "log"): return [(args[0], node if op == "exp" else self.make("rcp", args[0]))]
        if op == "sel": return [(args[1], self.make("sel", args[0], one, zero)), (args[2], self.make("sel", args[0], zero, one))]
        return []

def reached(g, outputs):
    seen, stack = set(), list(outputs)
    while stack:
        if (n := stack.pop()) not in seen and g.op[n] not in ("const", "in"): seen.add(n); stack += g.args[n]
    return seen

RULES = {"add": lambda a, b: a + b, "mul": lambda a, b: a * b, "rcp": lambda a: 1 / a, "exp": math.exp, "log": math.log,
         "lt": lambda a, b: a < b, "sel": lambda c, a, b: a if c else b}

def evaluate(g, outputs, inputs):
    v = []
    for op, args in zip(g.op, g.args): v.append(args[0] if op == "const" else inputs[args[0]] if op == "in" else RULES[op](*(v[i] for i in args)))
    return [v[n] for n in outputs]

def forward(g, outputs, inputs):
    lanes = {n: [g.constant(n == i) for i in inputs] for n in inputs}
    for n in sorted(reached(g, outputs)):
        d = [g.constant(0)] * len(inputs)
        for j, w in g.partials(n):
            if j in lanes: d = [g.add(have, g.mul(w, more)) for have, more in zip(d, lanes[j])]
        lanes[n] = d
    return [x for o in outputs for x in lanes[o]]

def eliminate(g, outputs, inputs):
    order = sorted(reached(g, outputs))
    before = {n: {} for n in order} | {("out", k): {o: g.constant(1)} for k, o in enumerate(outputs)}
    after = {n: {} for n in [*order, *inputs]}
    for n in order:
        for j, w in g.partials(n):
            if j in after: before[n][j] = after[j][n] = g.add(before[n].get(j, g.constant(0)), w)
    for k, o in enumerate(outputs): after[o][("out", k)] = g.constant(1)
    size = lambda n: len(before[n]) * len(after[n])
    heap = [(size(n), n) for n in order]
    heapq.heapify(heap)
    while heap:
        cost, n = heapq.heappop(heap)
        if n not in before or size(n) > cost:
            if n in before: heapq.heappush(heap, (size(n), n))
            continue
        for j in (sources := before.pop(n)): del after[j][n]
        for k in (targets := after.pop(n)): del before[k][n]
        for j, wj in sources.items():
            for k, wk in targets.items():
                before[k][j] = after[j][k] = g.add(before[k].get(j, g.constant(0)), g.mul(wj, wk))
        for m in [*sources, *targets]:
            if m in before and not isinstance(m, tuple): heapq.heappush(heap, (size(m), m))
    return [before[("out", k)].get(i, g.constant(0)) for k in range(len(outputs)) for i in inputs]

def body(g):
    (vds, vgs, vbs), c = (g.make("in", i) for i in range(3)), g.constant
    vth = g.add(c(0.45), g.mul(c(-0.2), g.make("exp", g.mul(c(0.5), vbs))))
    e = g.make("exp", g.mul(c(20), g.add(vgs, g.mul(c(-1), vth))))
    vov = g.mul(c(0.05), g.make("log", g.add(c(1), e)))
    v = g.make("sel", g.make("lt", vds, vov), vds, vov)
    current = g.mul(g.mul(g.mul(v, g.add(vov, g.mul(c(-0.5), v))), g.add(c(1), g.mul(c(0.1), vds))), g.make("rcp", g.add(c(1), g.mul(c(0.3), vov))))
    charge = g.mul(vov, g.add(vov, g.mul(c(0.3), v)))
    return [vds, vgs, vbs], [current, charge]

if __name__ == "__main__":
    inputs, outputs = body(g := Graph())
    lanes, edges = forward(g, outputs, inputs), eliminate(g, outputs, inputs)
    count = lambda extra: sum(g.op[n] == "mul" for n in reached(g, outputs + extra))
    rng, h = random.Random(1), 1e-6
    for _ in range(200):
        x = [rng.uniform(0.01, 1.8), rng.uniform(0, 1.8), rng.uniform(-0.5, 0)]
        a, b = evaluate(g, lanes, x), evaluate(g, edges, x)
        assert all(math.isclose(p, q, rel_tol=1e-12, abs_tol=1e-13) for p, q in zip(a, b))
        for i in range(3):
            up, down = ([v + s * h * (j == i) for j, v in enumerate(x)] for s in (1, -1))
            for k, (p, q) in enumerate(zip(evaluate(g, outputs, up), evaluate(g, outputs, down))):
                assert abs((p - q) / (2 * h) - b[3 * k + i]) < 1e-5 * (1 + abs(b[3 * k + i]))
    print(f"multiplications, values alone {count([])}; with forward lanes {count(lanes)}; with elimination {count(edges)}")
    assert count(edges) < count(lanes)
