"""seconds.py: seconds a G instruction of what the first thread does alone and of the shared runs' chain, by least squares over quiet clocks; then own-tree by them.
Chains from logs/layout_rw.txt and logs/steps.txt. On one worker the serial part is the same work as on eight."""
def fit(rows):
    aa = sum(x * x for x, y, t in rows); ab = sum(x * y for x, y, t in rows); bb = sum(y * y for x, y, t in rows)
    at = sum(x * t for x, y, t in rows); bt = sum(y * t for x, y, t in rows); d = aa * bb - ab * ab
    return (at * bb - ab * bt) / d, (aa * bt - ab * at) / d
OWN = 445.35  # G: the making of the solves' own factors and the solves behind them
# After own-tree: that part's chain at 4 and 8 workers.
TREE = {4: 92.8 + 32.9 + 1.6, 8: 54.0 + 23.6 + 1.2}
sets = {"Ryzen 9 3950X, 1, 4 and 8 workers": [(452.1, 534.4, 195.5), (452.1, 144.8, 140.9), (452.1, 78.2, 131.9)],
        "the lead's machine, 1 worker and 8 at three longest steps": [(445.8, 537.0, 319), (445.8, 78.2, 163), (215.9, 249.1, 156), (291.6, 48.9, 105)]}
for name, rows in sets.items():
    a, b = fit(rows)
    print(f"{name}: alone {a:.3f} s a G, shared {b:.3f}; told and read:", ", ".join(f"{a*x+b*y:.0f} for {t}" for x, y, t in rows))
    for p, shared in ((4, 144.8), (8, 78.2)):
        t = a * TREE[p] + b * (shared + rows[0][0] - OWN)
        print(f"   own-tree at {p}: {t:.0f} s, {rows[0][2]/t:.1f} times one core")
