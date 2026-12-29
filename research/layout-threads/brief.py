"""brief.py <log>: a line a run: alone, path and work in G instructions, cores at work, and work of one worker over the path: the bound of the gain by counts."""
import collections, sys
runs = collections.OrderedDict(); key = None
for line in open(sys.argv[1]):
    if line.startswith("== "): key = tuple(line.split()[1:3]); runs[key] = {}; continue
    if line.startswith("clock "):
        w = line.split(); runs[key][w[1]] = {k: int(v) for k, v in zip(w[2::2], w[3::2]) if v.isdigit()}
R = ["evaluate", "assemble", "factor", "solve", "step_control", "converge", "symbolic", "stamp_linear", "schedule", "output"]
for key, r in runs.items():
    path = {n: (r[n]["alone"] + r[n]["critical"]) / 1e9 for n in R if n in r}; work = {n: (r[n]["alone"] + r[n]["work"]) / 1e9 for n in R if n in r}; alone = {n: r[n]["alone"] / 1e9 for n in R if n in r}
    if key[1] == "w1": one = sum(work.values())
    p = sum(path.values())
    print(f"{key[0]:18s}{key[1]:4s} path {p:7.2f} gain {one/p:5.2f} at work {sum(work.values())/p:5.2f} alone {sum(alone.values())/p:4.0%} | " + "  ".join(f"{n[:5]} {path[n]:.2f}/{alone[n]:.2f}" for n in R[:7] if n in path))
