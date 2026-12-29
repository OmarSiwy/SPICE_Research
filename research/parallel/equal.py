"""The built climb against CMA-ES on equal terms, and one long climb against several short ones.

    python3 equal.py run <circuit-spice with equal.diff> <out.tsv> [starts (20)]     a line a round: problem, way, start, round, runs, best score so far, ms on 16 cores so far
    python3 equal.py table <out.tsv>

The named goals of `problems.py` with 12 and with 22 sizes, the five measures alone, as `searches.py` writes them for the program. The climb is the program's: `equal.diff` moves its spread by BR_SHIFT and has it
print every round, no more (BR_LITTLE is for `search_ends.py`); with itropt=1000 it goes on until it stops by itself. CMA-ES, 16 a round, is `methods.cma`, and the program runs its points. Start k is one guess, drawn from the ranges, for both; and a spread of its
own for the climb, draws of its own for CMA-ES. The ranges are the same for all, so that one least score holds for all. A round's time is its runs dealt out sixteen at a time at the prices of `rounds.py`: a whole run for CMA-ES.
"""
import collections, concurrent.futures, math, os, pathlib, random, re, subprocess, sys, tempfile
import numpy as np

BUDGET = {"miller12": (2000, 4000), "folded22": (8000, 16000)}  # runs: about what a climb takes in the program today, on which the line rests, and twice that
PRICES = {"miller12": (0.75, 0.24), "folded22": (1.31, 0.82)}
WIDTH = 16
MEASURE = {"gain": ".meas ac gain find vdb(out) at=10", "fu": ".meas ac fu when vdb(out)=0 fall=1", "pm": ".meas ac pm find vp(out) when vdb(out)=0 fall=1",
           "nin": ".meas noise nin find inoise_spectrum at=10k", "isup": ".meas dc isup max par('-i(vdd)')"}


def problem_of(name):
    import problems
    p = problems.ALL[name]
    return problems.Problem(name, p.body, p.sizes, p.goals, {}, ["tt"])


def start_of(p, k):
    r = random.Random(7000 + k)
    return np.array([least * (most / least) ** r.random() for _, least, most in p.sizes.values()]), r.random()


def climb(program, p, k):
    """Its rounds, and the score of the point it ends on by the way that CMA-ES is told its scores."""
    from problems import CARDS
    guess, shift = start_of(p, k)
    lines = ["equal", ".param dn=0 dp=0 kn=1 kp=1 vsup=1.8"] + [f".param {n}=opt1({g:.10g}, {a:.10g}, {b:.10g})" for g, (n, (_, a, b)) in zip(guess, p.sizes.items())]
    goals = [f"{MEASURE[n]} goal {side} {math.radians(goal) if n == 'pm' else goal:.10g} weight={weight}" for n, side, goal, weight in p.goals]
    text = "\n".join(lines) + "\n" + CARDS + p.body + "\n".join([".model how opt itropt=1000 relin=1e-5 relout=1e-6", ".ac dec 20 10 1g sweep optimize=opt1 results=gain,fu,pm,nin,isup model=how",
                                                              ".noise v(out) vin lin 1 10k 10k", ".dc vdd 1.8 1.8 1", *goals, ".end", ""])
    with tempfile.TemporaryDirectory() as folder:
        pathlib.Path(folder, "d.cir").write_text(text)
        told = subprocess.run([program, "d.cir", "threads=1", "out=o"], cwd=folder, capture_output=True, text=True, env=dict(os.environ, BR_SHIFT=repr(shift)))
    (whole, slope), n = PRICES[p.name], len(p.sizes)
    rows, before, ms = [], 0, 0.0
    for line in re.findall(r"(?m)^ROUND (.*)$", told.stderr):
        runs, best = int(line.split()[0]), float(line.split()[1])
        each, points = runs - before, runs - before if not rows else (runs - before) // (n + 1)
        ms += math.ceil(points / 16) * whole + math.ceil((each - points) / 16) * slope
        rows.append((runs, best, ms))
        before = runs
    at = np.array([[float(re.search(rf"(?m)^{x}\s+=\s+(\S+)", told.stdout)[1]) for x in p.sizes]])
    return rows, float(p.score(p.run(at))[0])


def cma(p, k):
    import methods
    guess, _ = start_of(p, k)
    way, rows, best = methods.cma(p, guess, 7000 + k, WIDTH), [], math.inf
    asked = next(way)
    while len(rows) * WIDTH < BUDGET[p.name][1]:
        values = p.run(methods.sizes(p, asked))
        best = min(best, float(p.score(values).min()))
        rows.append(((len(rows) + 1) * WIDTH, best, (len(rows) + 1) * PRICES[p.name][0]))
        asked = way.send(values)
    return rows, best


def one(job):
    program, name, way, k = job
    p = problem_of(name)
    rows, again = climb(program, p, k) if way == "climb" else cma(p, k)
    return job, rows, again


def at(rows, budget):
    """The score, and the time, when `budget` runs are spent or the way has stopped."""
    last = [r for r in rows if r[0] <= budget]
    return (last[-1][1], last[-1][2]) if last else (math.inf, 0.0)


def table(path):
    ways = collections.defaultdict(list)
    for line in open(path):
        name, way, k, _, runs, best, ms = line.split("\t")
        ways[name, way, int(k)].append((int(runs), float(best), float(ms)))
    for name, budgets in BUDGET.items():
        climbs, others = ([rows for (n, w, _), rows in sorted(ways.items()) if (n, w) == (name, which)] for which in ("climb", "cma"))
        least = min(rows[-1][1] for rows in climbs + others)
        scores = (1.01 * least, 1.1 * least) if least > 1e-4 else (1e-4, 1e-2)
        print(f"\n{name}: {len(climbs)} and {len(others)} starts, the least score {least:.4g}; a climb that is let go stops by itself after {np.median([r[-1][0] for r in climbs]):.0f} runs in the middle, from {min(r[-1][0] for r in climbs)} to {max(r[-1][0] for r in climbs)}")
        for budget in budgets:
            print(f"  {budget} runs {'':24} under {scores[0]:.4g}  under {scores[1]:.4g}   middle end   a quarter under   ms on 16 cores")
            draws = {"one climb": [at(r, budget) for r in climbs], "CMA-ES, 16 a round": [at(r, budget) for r in others]}
            r = random.Random(1)
            for count in (2, 4):
                draws[f"{count} climbs of {budget // count}"] = [group(r.sample(climbs, count), [budget // count] * count) for _ in range(4000)]
            draws["climbs to their stop, then anew"] = [anew(r.sample(climbs, len(climbs)), budget) for _ in range(4000)]
            for say, ends in draws.items():
                scored = sorted(e[0] for e in ends)
                n = len(scored)
                share = [sum(s <= x for s in scored) / n for x in scores]
                print(f"  {say:36} {share[0]:9.0%} {share[1]:11.0%} {(scored[(n - 1) // 2] + scored[n // 2]) / 2:14.4g} {scored[n // 4]:14.4g} {np.median([e[1] for e in ends]):14.0f}")


def group(climbs, budgets):
    ends = [at(rows, b) for rows, b in zip(climbs, budgets)]
    return min(e[0] for e in ends), sum(e[1] for e in ends)


def anew(climbs, budget):
    best, ms = math.inf, 0.0
    for rows in climbs:
        score, took = at(rows, budget)
        best, ms, budget = min(best, score), ms + took, budget - rows[-1][0]
        if budget <= 0:
            break
    return best, ms


if __name__ == "__main__":
    if sys.argv[1] == "table":
        table(sys.argv[2])
    else:
        program, path, starts = sys.argv[2], sys.argv[3], int(sys.argv[4]) if len(sys.argv) > 4 else 20
        os.environ["CIRCUIT"] = program
        os.environ.setdefault("SIDE", "1")
        with concurrent.futures.ProcessPoolExecutor(int(os.environ.get("JOBS", "20"))) as pool, open(path, "w") as file:
            for (_, name, way, k), rows, again in pool.map(one, [(program, n, w, k) for n in BUDGET for w in ("climb", "cma") for k in range(1, starts + 1)]):
                file.writelines(f"{name}\t{way}\t{k}\t{i}\t{r}\t{b:.8g}\t{ms:.2f}\n" for i, (r, b, ms) in enumerate(rows, 1))
                print(f"{name} {way} {k}: {rows[-1][1]:.6g}, asked again {again:.6g}, {len(rows)} rounds, {rows[-1][0]} runs", flush=True)
