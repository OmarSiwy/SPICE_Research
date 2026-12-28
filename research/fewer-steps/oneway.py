"""One way of spreading for every circuit, instead of the best of each by hindsight: what would be left for a rule that only has the answer, and no luck.

    python3 oneway.py <known.jsonl> <front.jsonl>
"""
import json, sys, math, collections
grids = sys.argv[1]
sys.argv = ["judge.py", "none", sys.argv[2]]
source = open("judge.py").read().rsplit("\n\n", 1)[0]
exec(source)
of = collections.defaultdict(dict)
for r in map(json.loads, open(grids)): of[r["circuit"]][r["grid"]] = r
print()
rows = []
for way in sorted({g.rsplit(" ", 1)[0] for d in of.values() for g in d if g != "today"}):
    works, low = {}, 0
    for n, d in of.items():
        runs = [r for g, r in d.items() if g.rsplit(" ", 1)[0] == way and r["work"] > 0]
        if n in OUT or len(runs) < 3: continue
        read = [work_at(d["today"]["errors"][r][k], [(x["errors"][r][k], x["work"]) for x in runs]) for r, k in READINGS]
        works[n] = max(read)[0] / d["today"]["work"]; low += any(m < 0 for _, m in read)
    whole, each = by_kind(works)
    rows.append((whole, way, len(works), low, max(works.items(), key=lambda p: p[1]), each))
for whole, way, count, low, worst, each in sorted(rows)[:6]:
    print(f"{way:32} {whole:.2f} over {count} circuits, {low} lower bounds, the worst {worst[0]} {worst[1]:.2f}; " + ", ".join(f"{k} {v:.2f}" for k, v in each.items()))
