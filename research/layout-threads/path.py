"""path.py <log>: the critical path of making the whole matrix's factor node by node of the tree, by the instructions each node took, over all of a run's factors."""
import sys
total = {p: 0 for p in (1, 2, 4, 8, 16)}; count = 0; rows = None; share = [0] * 31
for line in open(sys.argv[1]):
    if not line.startswith("nodes "): continue
    a, b = line[6:].split(" rows "); w = list(map(int, a.split())); rows = list(map(int, b.split())); parts = (len(w) + 1) // 2; count += 1
    share = [x + y for x, y in zip(share, w)]
    lo, hi, kids = [], [], []
    for p in range(parts): lo.append(p); hi.append(p + 1); kids.append(())
    below, width = 0, parts
    while width > 1:
        for pair in range(width // 2):
            c = (below + 2 * pair, below + 2 * pair + 1); lo.append(lo[c[0]]); hi.append(hi[c[1]]); kids.append(c)
        below += width; width //= 2
    for units in total:
        size = parts // units
        def end(n):
            if hi[n] - lo[n] <= size: return sum(w[k] for k in range(len(w)) if lo[k] >= lo[n] and hi[k] <= hi[n])
            return w[n] + max(map(end, kids[n]))
        total[units] += end(len(w) - 1)
print(count, "factors; rows by node", rows); print("share of the work by node, %", [round(100 * s / sum(share), 1) for s in share])
for units, path in total.items(): print(f"{units:2d} workers: path {path/1e9:7.2f} G, gain {total[1]/path:.2f}")
