"""Circuit graph, orderings, symbolic factor and the task graph of one Newton iteration (critical-path study).
The 13 circuits come from compare.py itself. Costs are r2's 1-worker regions (EPYC 9654), see critical_path.py."""
import sys, heapq, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from describe import m as cmp
import numpy as np

def circuit(name):
    """Free nodes, device terminal lists and couplings. Nodes a source fixes leave the graph (singletons)."""
    d = cmp.CASES[name]()
    fixed = {"0"}
    for _, p, q, _, _ in d.sources:
        fixed.add(p if q == "0" else q)
    nodes = [n for n in d.nodes if n not in fixed]; idx = {n: i for i, n in enumerate(nodes)}
    dev = [[idx[t] for t in dict.fromkeys(tr[1:]) if t in idx] for tr in d.transistors]
    adj = [set() for _ in nodes]
    def link(ts):
        for a in ts:
            for b in ts:
                if a != b: adj[a].add(b)
    for ts in dev: link(ts)
    for a, b, _ in d.resistors + (d.capacitors if d.analysis[0] != "op" else []):
        link([idx[t] for t in (a, b) if t in idx])
    return len(nodes), dev, adj

def min_degree(n, adj):
    """Exact minimum degree with lazy heap, lowest index first on ties (what the core's rule does on these graphs)."""
    a = [set(s) for s in adj]; h = [(len(s), i) for i, s in enumerate(a)]; heapq.heapify(h)
    done = [False]*n; order = []
    while h:
        d, v = heapq.heappop(h)
        if done[v] or d != len(a[v]): continue
        done[v] = True; order.append(v); nb = a[v]
        for u in nb:
            s = a[u]; s |= nb; s.discard(u); s.discard(v); heapq.heappush(h, (len(s), u))
        a[v] = None
    return order

def metis(n, adj):
    import pymetis
    perm, _ = pymetis.nested_dissection(adjacency=[np.array(sorted(s), dtype=np.int64) for s in adj])
    return list(map(int, perm))

def symbolic(n, adj, order):
    """Elimination tree, column structures (as counts) and first-owner of every node, in elimination order."""
    pos = [0]*n
    for k, v in enumerate(order): pos[v] = k
    struct = [None]*n; parent = [-1]*n; kids = [[] for _ in range(n)]; count = [0]*n
    for k in range(n):
        s = {pos[u] for u in adj[order[k]] if pos[u] > k}
        for c in kids[k]:
            s |= struct[c]; struct[c] = None
        s.discard(k); struct[k] = s; count[k] = len(s)
        if s: parent[k] = min(s); kids[parent[k]].append(k)
    return pos, parent, kids, count
