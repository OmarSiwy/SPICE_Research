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
        if key not in self.memo:
            self.memo[key] = len(self.op)
            self.op.append(op)
            self.args.append(args)
        return self.memo[key]

    def constant(self, value):
        return self.make("const", float(value))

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
        one = self.constant(1)
        if op == "add": return [(args[0], one), (args[1], one)]
        if op == "mul": return [(args[0], args[1]), (args[1], args[0])]
        if op == "rcp": return [(args[0], self.mul(self.constant(-1), self.mul(node, node)))]
        if op == "exp": return [(args[0], node)]
        if op == "log": return [(args[0], self.make("rcp", args[0]))]
        if op == "sel":
            c, a, b = args
            return [(a, self.make("sel", c, one, self.constant(0))), (b, self.make("sel", c, self.constant(0), one))]
        return []

def reached(g, outputs):
    seen, stack = set(), list(outputs)
    while stack:
        n = stack.pop()
        if n not in seen and g.op[n] not in ("const", "in"):
            seen.add(n)
            stack += g.args[n]
    return seen

def evaluate(g, outputs, inputs):
    v = {}
    for n in range(len(g.op)):
        op, a = g.op[n], g.args[n]
        x = [v[i] for i in a] if op not in ("const", "in") else a
        v[n] = {"const": lambda: x[0], "in": lambda: inputs[x[0]], "add": lambda: x[0] + x[1], "mul": lambda: x[0] * x[1],
                "rcp": lambda: 1 / x[0], "exp": lambda: math.exp(x[0]), "log": lambda: math.log(x[0]),
                "lt": lambda: x[0] < x[1], "sel": lambda: x[1] if x[0] else x[2]}[op]()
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
        if n not in before: continue
        if size(n) > cost:
            heapq.heappush(heap, (size(n), n)); continue
        sources, targets = before.pop(n), after.pop(n)
        for j in sources: del after[j][n]
        for k in targets: del before[k][n]
        for j, wj in sources.items():
            for k, wk in targets.items():
                before[k][j] = after[j][k] = g.add(before[k].get(j, g.constant(0)), g.mul(wj, wk))
        for m in [*sources, *targets]:
            if m in before and not isinstance(m, tuple): heapq.heappush(heap, (size(m), m))
    return [before[("out", k)].get(i, g.constant(0)) for k in range(len(outputs)) for i in inputs]

def body(g):
    vds, vgs, vbs = (g.make("in", i) for i in range(3))
    c = g.constant
    vth = g.add(c(0.45), g.mul(c(-0.2), g.make("exp", g.mul(c(0.5), vbs))))
    e = g.make("exp", g.mul(c(20), g.add(vgs, g.mul(c(-1), vth))))
    vov = g.mul(c(0.05), g.make("log", g.add(c(1), e)))
    v = g.make("sel", g.make("lt", vds, vov), vds, vov)
    current = g.mul(g.mul(g.mul(v, g.add(vov, g.mul(c(-0.5), v))), g.add(c(1), g.mul(c(0.1), vds))), g.make("rcp", g.add(c(1), g.mul(c(0.3), vov))))
    charge = g.mul(vov, g.add(vov, g.mul(c(0.3), v)))
    return [vds, vgs, vbs], [current, charge]

if __name__ == "__main__":
    g = Graph()
    inputs, outputs = body(g)
    lanes, edges = forward(g, outputs, inputs), eliminate(g, outputs, inputs)
    count = lambda extra: sum(g.op[n] == "mul" for n in reached(g, outputs + extra))
    rng, h = random.Random(1), 1e-6
    for _ in range(200):
        x = [rng.uniform(0.01, 1.8), rng.uniform(0, 1.8), rng.uniform(-0.5, 0)]
        a, b = evaluate(g, lanes, x), evaluate(g, edges, x)
        assert all(math.isclose(p, q, rel_tol=1e-12, abs_tol=1e-13) for p, q in zip(a, b))
        for k in range(2):
            for i in range(3):
                up, down = [*x], [*x]
                up[i] += h; down[i] -= h
                slope = (evaluate(g, outputs, up)[k] - evaluate(g, outputs, down)[k]) / (2 * h)
                assert abs(slope - b[3 * k + i]) < 1e-5 * (1 + abs(slope))
    print(f"multiplications, values alone {count([])}; with forward lanes {count(lanes)}; with elimination {count(edges)}")
    assert count(edges) < count(lanes)
