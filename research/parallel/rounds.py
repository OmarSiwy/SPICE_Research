"""Rounds and runs that each method takes to within 1% of the best score.

    python3 rounds.py run [problem=...] [method=...] [starts=10]     a line a round into rounds.tsv: problem, method, start, round, runs, best score so far
    python3 rounds.py table [score]                                  the medians, `score` in place of 1e-6 for every goal met
    python3 rounds.py ways                                           the four ways side by side in milliseconds, and the starts each fails from
"""
import concurrent.futures, lzma, math, os, pathlib, sys, time
import numpy as np
import methods
import problems

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / "rounds.tsv"
METHODS = {
    "climb": lambda p, g, s: methods.climb(p, g, s),
    # A start is one point of 1 + 8n, so that ten of them are nearly one search; with a spread of its own each is another. The first is the program's.
    "climb-s": lambda p, g, s: methods.climb(p, g, s, shift=np.random.default_rng(2000 + s).uniform() if s else 0.5),
    "climb-t4": lambda p, g, s: methods.climb(p, g, s, tries=4),
    "surface-16": lambda p, g, s: methods.surface(p, g, s, 16),
    "surface-64": lambda p, g, s: methods.surface(p, g, s, 64),
    "surface-256": lambda p, g, s: methods.surface(p, g, s, 256),
    "joint-16": lambda p, g, s: methods.surface(p, g, s, 16, ends=True),
    "joint-64": lambda p, g, s: methods.surface(p, g, s, 64, ends=True),
    "cma-16": lambda p, g, s: methods.cma(p, g, s, 16),
    "cma-64": lambda p, g, s: methods.cma(p, g, s, 64),
    "cma-256": lambda p, g, s: methods.cma(p, g, s, 256),
    "bo-16": lambda p, g, s: methods.bo(p, g, s, 16),
    "bo-64": lambda p, g, s: methods.bo(p, g, s, 64),
}
LONGEST = {"climb": 100, "climb-s": 100, "climb-t4": 100, "surface-16": 60, "surface-64": 40, "surface-256": 20, "joint-16": 100, "joint-64": 100, "cma-16": 400, "cma-64": 200, "cma-256": 100, "bo-16": 60, "bo-64": 30}


def start_of(problem, number):
    if number == 0:
        return problem.guess
    rng = np.random.default_rng(1000 + number)
    for _ in range(200):
        at = methods.sizes(problem, rng.uniform(size=len(problem.least)))
        if math.isfinite(problem.score(problem.run(at))[0]):
            return at
    raise SystemExit("no start with a value")


def drive(name, method, number):
    problem = problems.ALL[name]
    way = METHODS[method](problem, start_of(problem, number), number)
    lines, runs, best, began = [], 0, math.inf, time.time()
    asked = next(way)
    for round_ in range(1, LONGEST[method] + 1):
        values = problem.run(methods.sizes(problem, asked))
        runs += len(asked) * len(problem.corners)
        best = min(best, float(problem.score(values).min()))
        lines.append(f"{name}\t{method}\t{number}\t{round_}\t{runs}\t{best:.8g}")
        if best < MET:
            break
        try:
            asked = way.send(values)
        except StopIteration:
            break
    return lines, f"{name} {method} {number}: {best:.6g} in {round_} rounds, {runs} runs, {time.time() - began:.0f} s"


MET = 1e-6  # climb.zig's: under this score every goal is met, and nobody asks for more
SLOPES = 1.5  # what a point with all its slopes costs where they need no run of their own, in runs


def freed(method, each, n, corners):
    """The runs a round where slopes need none: every round of `climb` behind the spread, and those of a joint method's way."""
    whole = (n + 1) * corners
    if method.startswith("climb"):
        return np.concatenate([each[:1], np.ceil(each[1:] / (n + 1) * SLOPES)])
    return np.where(each == whole, np.ceil(corners * SLOPES), each)


def table(within=0.01):
    ways = {}
    text = OUT.read_text() if OUT.exists() else lzma.open(f"{OUT}.xz", "rt").read()
    for line in text.splitlines():
        name, method, start, _, runs, best = line.split("\t")
        ways.setdefault((name, method, int(start)), []).append((int(runs), float(best)))
    for name, problem in problems.ALL.items():
        mine = {k: v for k, v in ways.items() if k[0] == name}
        if not mine:
            continue
        least = min(v[-1][1] for v in mine.values())
        n, corners = len(problem.sizes), len(problem.corners)
        print(f"\n{name}: {n} sizes, {corners} corners, least score {least:.6g}; medians to within {100 * within:g}%")
        print(f"{'method':12s} reached  rounds   runs  | in runs of time: 1 core  8 cores 16 cores  a card")
        for method in dict.fromkeys(k[1] for k in mine):
            for free in ([False, True] if method.startswith(("climb", "joint")) else [False]):
                rows = []
                for way in (v for k, v in mine.items() if k[1] == method):
                    at = next((i for i, (_, best) in enumerate(way) if best <= max(least * (1 + within), MET)), None)
                    each = np.diff([0] + [r for r, _ in way[:None if at is None else at + 1]])
                    if free:
                        each = freed(method, each, n, corners)
                    late = at is None
                    rows.append([late, math.inf if late else at + 1, math.inf if late else each.sum()] + [math.inf if late else np.ceil(each / p).sum() for p in (1, 8, 16, 1 << 20)])
                rows = np.array(rows, float)
                middle = np.median(rows[:, 1:], 0)
                print(f"{method + (' +' if free else ''):12s} {int((rows[:, 0] == 0).sum()):3d}/{len(rows):<3d} {middle[0]:7.1f} {middle[1]:7.0f} | {middle[2]:16.0f} {middle[3]:8.0f} {middle[4]:8.0f} {middle[5]:8.1f}")


# Milliseconds of a whole run and of a slope (KR18) on one core, main 1cc14f34, 29 December 2026, through timed.sh; five corners are five runs of the second.
PRICES = {"miller5": (0.79, 0.24), "miller12": (0.75, 0.24), "corners12": (0.75, 0.24), "folded22": (1.31, 0.82)}


def side_by_side(within=0.01):
    """Every start is another search: the climb's have a spread of their own (`climb-s`). The time of a round on 16 cores is that of its runs dealt out sixteen at a time, a climb's points before their slopes; what a way thinks is not in it."""
    ways = {}
    for line in lzma.open(f"{OUT}.xz", "rt").read().splitlines():
        name, method, start, _, runs, best = line.split("\t")
        ways.setdefault((name, method), {}).setdefault(int(start), []).append((int(runs), float(best)))
    print(f"{'problem':10} {'way':11} {'arrives':>7} {'rounds':>6} {'runs':>6} {'ms, 1 core':>10} {'16 cores':>8}  the scores where it ends short of that")
    for name, problem in problems.ALL.items():
        least = min(rows[-1][1] for (p, _), starts in ways.items() if p == name for rows in starts.values())
        enough = max(least * (1 + within), 1e-4)
        n, corners, (whole, slope) = len(problem.sizes), len(problem.corners), PRICES[name]
        for method in ("climb-s", "surface-16", "cma-16", "bo-16"):
            rows, fails = [], []
            for start, way in sorted(ways[name, method].items()):
                at = next((i for i, (_, best) in enumerate(way) if best <= enough), None)
                if at is None:
                    fails.append(f"{way[-1][1]:.3g}")
                    continue
                each = np.diff([0] + [r for r, _ in way[:at + 1]])
                points = np.concatenate([each[:1], each[1:] / (n + 1)]) if method == "climb-s" else each
                slopes = each - points
                rows.append((at + 1, each.sum(), (points * whole + slopes * slope).sum(), (np.ceil(points / 16) * whole + np.ceil(slopes / 16) * slope).sum()))
            told = "%6.1f %6.0f %10.0f %8.1f" % tuple(np.median(np.array(rows, float), 0)) if rows else f"{'none':>6} {'':6} {'':10} {'':8}"
            print(f"{name:10} {method:11} {len(rows):3} of {len(rows) + len(fails):<2}{told}  {', '.join(fails) if fails else 'none'}")
        print(f"{'':10} enough is {enough:.6g}, the least any found {least:.6g}")


def main(arguments):
    asked = dict(a.split("=") for a in arguments if "=" in a)
    names = asked.get("problem", ",".join(problems.ALL)).split(",")
    chosen = asked.get("method", ",".join(METHODS)).split(",")
    jobs = [(p, m, s) for p in names for m in chosen for s in range(int(asked.get("starts", 10)))]
    done = {tuple(l.split("\t")[:3]) for l in OUT.read_text().splitlines()} if OUT.exists() else set()
    jobs = [j for j in jobs if (j[0], j[1], str(j[2])) not in done]
    with concurrent.futures.ProcessPoolExecutor(int(os.environ.get("JOBS", "8"))) as pool:
        for future in concurrent.futures.as_completed([pool.submit(drive, *j) for j in jobs]):
            lines, said = future.result()
            with open(OUT, "a") as file:
                file.write("\n".join(lines) + "\n")
            print(said, flush=True)


if __name__ == "__main__":
    if sys.argv[1] == "table":
        MET = float(sys.argv[2]) if len(sys.argv) > 2 else MET
        table()
    elif sys.argv[1] == "ways":
        side_by_side()
    else:
        main(sys.argv[2:])
