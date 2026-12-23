#!/usr/bin/env python3
"""ES-bbd and lin-hylu, by counts on real patterns: python3 blocks.py <columns program> <pattern folder> <name>...

Border: METIS cuts the circuit into 16 or 64 parts; the fewest ends of cut edges, taken greedily, are the border; every
part keeps METIS's nested-dissection order inside, the border minimum degree among itself. Pairs of the border's columns,
fill counted exactly, over all pairs of nested dissection and of minimum degree. Dense rows (supplies) go to the border.
Columns: share of pairs and entries by the width of a column's supernode, under the better of the two orders.
"""
import subprocess, sys
import numpy as np, pymetis, scipy.sparse as sp

program, folder, names = sys.argv[1], sys.argv[2], sys.argv[3:]


def count(name, order, border=0):
    out = subprocess.run([program, f"{folder}/{name}.pattern", order, str(border)], capture_output=True, text=True, check=True).stdout.split()
    return [float(x) for x in out]


for name in names:
    w = np.fromfile(f"{folder}/{name}.pattern", "<u4")
    n, nnz = int(w[0]), int(w[1])
    a = sp.csc_matrix((np.ones(nnz), w[n + 3:n + 3 + nnz].astype(np.int64), w[2:n + 3].astype(np.int64)), shape=(n, n))
    g = (a + a.T).tocsr(); g.setdiag(0); g.eliminate_zeros()
    degree = np.diff(g.indptr)
    dense = degree > max(16, 10 * np.sqrt(n))
    orders = {k: f"{folder}/{name}.{k}.order" for k in ("metis", "amd")}
    whole = {k: count(name, o) for k, o in orders.items()}
    best = min(whole, key=lambda k: whole[k][1])
    c = whole[best]
    classes = ("1", "2-3", "4-7", "8-31", "32+")
    print(f"{name}: {n} unknowns, {dense.sum()} dense; pairs metis {whole['metis'][1]:.3g}, amd {whole['amd'][1]:.3g}")
    print("  columns by supernode width (share of columns, pairs, entries), " + best + ": " + "; ".join(f"{k}: {c[4 + 3 * i] / n:.0%}, {c[5 + 3 * i] / c[1]:.1%}, {c[6 + 3 * i] / c[2]:.1%}" for i, k in enumerate(classes)))
    place = np.empty(n, int); place[np.fromfile(orders["metis"], "<u4")] = np.arange(n)
    for parts in (16, 64):
        keep = np.flatnonzero(~dense)
        inner = g[keep][:, keep].tocsr()
        part = np.full(n, -1); part[keep] = pymetis.part_graph(parts, xadj=inner.indptr, adjncy=inner.indices)[1]
        r, q = g.nonzero()
        cut = (part[r] != part[q]) & (part[r] >= 0) & (part[q] >= 0)
        edges = sp.csr_matrix((np.ones(cut.sum()), (r[cut], q[cut])), shape=(n, n))
        border = dense.copy()
        left = np.diff(edges.indptr).astype(float)
        import heapq
        heap = [(-d, v) for v, d in enumerate(left) if d]; heapq.heapify(heap)
        while heap:                                     # the end with most cut edges left joins the border
            d, v = heapq.heappop(heap)
            if border[v] or left[v] == 0: continue
            if -d != left[v]: heapq.heappush(heap, (-left[v], v)); continue
            border[v] = True
            for u in edges.indices[edges.indptr[v]:edges.indptr[v + 1]]:
                if not border[u]: left[u] -= 1
        b = int(border.sum())
        inside = np.flatnonzero(~border); inside = inside[np.lexsort((place[inside], part[inside]))]
        outer = np.flatnonzero(border); outer = outer[np.argsort(place[outer])]
        np.concatenate([inside, outer]).astype("<u4").tofile("/tmp/bbd.order")
        t = count(name, "/tmp/bbd.order", b)
        biggest = np.bincount(part[inside]).max()
        print(f"  {parts} parts: border {b} ({b / n:.1%}), largest part {biggest}; pairs {t[1]:.3g}, {t[1] / whole['metis'][1]:.2f} of nested dissection's; border's {t[3]:.3g}, {t[3] / whole['metis'][1]:.0%} of nested dissection's all, {t[3] / whole[best][1]:.0%} of the better order's", flush=True)
