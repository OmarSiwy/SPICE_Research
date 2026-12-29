"""How many of the circuits under 3 could pass it, by what is taken away: the start of the process, the loop's frames, or both. Arithmetic on race.tsv (bare walls) and classes.tsv (instructions by class); measures nothing.

    python3 -B bound.py race.tsv classes.tsv [rows]     MOST=<unknowns>: only circuits of so many or fewer have their loop shortened"""
import os, sys
MOST = int(os.environ.get("MOST", 1 << 30))
asked = sys.argv[1:]
START = int(os.environ.get("START", 750))  # us of the bare start and exit that need not be: 1,037 (ours, a name it does not know) less 282 (an empty static program), least of 15 in the same turns
HARNESS = 1250  # us that taskset and Python's subprocess put on both sides of a run in final.jsonl
walls = {}
for line in open(asked[0]):
    f = line.rstrip("\n").split("\t")
    walls.setdefault(f[0], {})[f[1]] = f
rows = [line.rstrip("\n").split("\t") for line in open(asked[1])][1:]
ways = {"as it is": (0, 1, 1), "start": (1, 1, 1), "loop / 2": (0, 0.5, 0.5), "loop / 3": (0, 1 / 3, 1 / 3), "loop / 5": (0, 0.2, 0.2), "start, loop / 2": (1, 0.5, 0.5), "start, loop / 3": (1, 1 / 3, 1 / 3), "start, loop / 5": (1, 0.2, 0.2), "start, loop / 10": (1, 0.1, 0.1), "start, no loop": (1, 0, 0),
        # Apart: the pull, the factor and the solve, which a flat list takes, and the passes of a step.
        "start, list .3": (1, 0.3, 1), "start, passes .5": (1, 1, 0.5), "list .3, passes .5": (1, 0.3, 0.5), "list .3, passes .3": (1, 0.3, 0.3)}
import race
known = race.record()
passed, harnessed, under, shown = dict.fromkeys(ways, 0), dict.fromkeys(ways, 0), 0, []
gains = {w: [] for w in ways}
for f in rows:
    name = f[0]
    if len(f) < 11 or known[name][1] / known[name][0] >= 3:
        continue
    under += 1
    if name in walls:
        ours, check, rival = float(walls[name]["ours"][2]), float(walls[name]["check"][2]), float(walls[name]["ngspice"][2])
    else:
        ours, rival = known[name][0] * 1e6 - HARNESS, known[name][1] * 1e6 - HARNESS; check = 1300
    model, frames, other = float(f[6]), sum(map(float, f[7:10])), float(f[10])
    share = frames / (model + frames + other); core = share * (float(f[7]) + float(f[8])) / frames if frames else 0
    row = []
    for way, (start, core_left, passes_left) in ways.items():
        t = ours - start * START - (ours - check) * (core * (1 - core_left) + (share - core) * (1 - passes_left)) * (int(f[1]) <= MOST)
        passed[way] += rival / t >= 3
        harnessed[way] += (rival + HARNESS) / (t + HARNESS) >= 3
        gains[way].append(rival / t)
        row.append(rival / t)
    shown.append((name, ours, rival, share, row))
print(f"{under} circuits under 3 in final.jsonl; over 3, bare, with:")
for way in ways:
    g = sorted(gains[way])
    print(f"  {way:18s} {passed[way]:3d}   as final.py times them {harnessed[way]:3d}   median of these {g[len(g) // 2]:.2f}")
if len(asked) > 2:
    print("name, ours, ngspice (us, bare), frames' share, times faster:", *ways, sep=" | ")
    for name, ours, rival, share, row in shown:
        print(f"{name:26s} {ours:9.0f} {rival:9.0f} {share:5.2f} ", *(f"{r:5.2f}" for r in row))
