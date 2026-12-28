"""Rounds and runs that each method takes to within 1% of the best score.

    python3 rounds.py run [problem=...] [method=...] [starts=10]     a line a round into rounds.tsv: problem, method, start, round, runs, best score so far
    python3 rounds.py table                                          the medians and the verdicts of README.md's lines
"""
import concurrent.futures, math, os, pathlib, sys, time
import numpy as np
import methods
import problems

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / "rounds.tsv"
METHODS = {
    "climb": lambda p, g, s: methods.climb(p, g, s),
    "climb-t4": lambda p, g, s: methods.climb(p, g, s, tries=4),
    "surface-16": lambda p, g, s: methods.surface(p, g, s, 16),
    "surface-64": lambda p, g, s: methods.surface(p, g, s, 64),
    "surface-256": lambda p, g, s: methods.surface(p, g, s, 256),
    "cma-16": lambda p, g, s: methods.cma(p, g, s, 16),
    "cma-64": lambda p, g, s: methods.cma(p, g, s, 64),
    "cma-256": lambda p, g, s: methods.cma(p, g, s, 256),
    "bo-16": lambda p, g, s: methods.bo(p, g, s, 16),
    "bo-64": lambda p, g, s: methods.bo(p, g, s, 64),
}
LONGEST = {"climb": 100, "climb-t4": 100, "surface-16": 60, "surface-64": 40, "surface-256": 20, "cma-16": 400, "cma-64": 200, "cma-256": 100, "bo-16": 60, "bo-64": 30}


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
        try:
            asked = way.send(values)
        except StopIteration:
            break
    return lines, f"{name} {method} {number}: {best:.6g} in {round_} rounds, {runs} runs, {time.time() - began:.0f} s"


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
    main(sys.argv[2:])
