"""Whether a search takes more rounds for the errors of its slopes: search_rounds.py <the program of search_slopes.py> <deck of searches.py>...

Each deck three ways: as main runs it; begun at the point's own operating point, by which the tolerance's part of a slope's error is gone; and with 200
frequencies a decade in place of 20, by which the crossing's straight line is. Printed per number of sizes: rounds and runs in the middle and on the mean, how
many searches were still going at their last round (100), the ends against the first way's, each by its own score, and in how many problems a way took fewer
rounds than the first or more.
"""
import collections, concurrent.futures, os, re, subprocess, sys, tempfile

P, *DECKS = sys.argv[1:]
WAYS = {"as it is": ({"BR_OFF": "1"}, 20), "no tolerance": ({}, 20), "no line": ({"BR_OFF": "1"}, 200)}


def run(job):
    deck, way = job
    more, a_decade = WAYS[way]
    text = open(deck).read()
    with tempfile.TemporaryDirectory() as t:
        open(f"{t}/d.cir", "w").write(text.replace(".ac dec 20 ", f".ac dec {a_decade} "))
        told = subprocess.run([P, "d.cir", "threads=1", "out=o"], cwd=t, capture_output=True, text=True, env=dict(os.environ, **more)).stdout
    counts, score = re.search(r"(\d+) runs in (\d+) generations", told), re.search(r"(?m)^score +=\s+(\S+)", told)
    return len(re.findall("=opt1", text.split(".ac dec")[0])) or text.count("=opt1("), deck, way, int(counts[2]), int(counts[1]), float(score[1])


found = collections.defaultdict(dict)
with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("SIDE", "24"))) as pool:
    for n, deck, way, rounds, runs, score in pool.map(run, [(d, w) for d in DECKS for w in WAYS]):
        found[n, deck][way] = rounds, runs, score
middle = lambda v: sorted(v)[len(v) // 2]
for n in sorted({n for n, _ in found}):
    all_of = [ways for (m, _), ways in found.items() if m == n]
    for way in WAYS:
        rounds, runs, score = ([w[way][i] for w in all_of] for i in range(3))
        first = [w["as it is"] for w in all_of]
        fewer, more = (sum(s * (r - f[0]) > 0 for r, f in zip(rounds, first)) for s in (-1, 1))
        lower, higher = (sum(s * (x - f[2]) > 1e-4 * max(f[2], 1e-3) for x, f in zip(score, first)) for s in (-1, 1))
        print(f"{n:3} sizes, {len(all_of):3} problems, {way:13} rounds {middle(rounds):3} {sum(rounds)/len(rounds):6.1f}  runs {middle(runs):5} {sum(runs)/len(runs):7.0f}  at the last round {sum(r >= 100 for r in rounds):3}"
              f"  mean score {sum(score)/len(score):.5f}  rounds fewer {fewer}, more {more}; ends lower {lower}, higher {higher}")
