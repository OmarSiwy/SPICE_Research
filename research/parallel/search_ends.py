"""When a search ends, and whether several spreads are worth more than one long climb, on the decks that `searches.py` writes: the drawn problems and the named one of each size.

    python3 search_ends.py <circuit-spice with equal.diff> <folder of the decks>

*Spreads:* four climbs of at most 100 rounds from spreads of their own (shares moved by 0, a quarter, a half and three quarters) against one of at most 400; and the same four cut where they have used the runs of the long one together.
*The end:* what the words of the `.model` do, and with BR_LITTLE how many rounds of little gain, one after the other, end a way (a round that is no better ends nothing and is not counted).
"""
import concurrent.futures, glob, math, os, re, statistics, subprocess, sys, tempfile

P, S = sys.argv[1:3]
SET = ".model how opt itropt=100 relin=1e-5 relout=1e-6"
decks = lambda name, count: [f"{S}/{name}_None.cir"] + sorted(glob.glob(f"{S}/{name}_[0-9]*.cir"), key=lambda p: int(re.findall(r"\d+", p)[-1]))[:count]


def run(job):
    """The rounds, (runs, best score so far), of one search."""
    deck, model, more = job
    text = open(deck).read()
    assert text.count(SET) == 1
    with tempfile.TemporaryDirectory() as folder:
        open(folder + "/d.cir", "w").write(text.replace(SET, model))
        told = subprocess.run([P, "d.cir", "threads=1", "out=o"], cwd=folder, capture_output=True, text=True, env=dict(os.environ, **more))
    end = float(re.search(r"(?m)^score +=\s+(\S+)", told.stdout)[1])
    rows = [(int(a), float(b)) for a, b in re.findall(r"(?m)^ROUND (\d+) (\S+)$", told.stderr)]
    assert abs(rows[-1][1] - end) <= 1e-5 * max(end, 1e-6), (deck, rows[-1], end)
    return rows


def upto(rows, runs):
    return next(best for used, best in reversed(rows) if used <= runs or used == rows[0][0])


def say(what, ends, runs, base=None):
    ends = list(ends)
    more = f"  over 1% higher {sum(e > 1.01 * max(b, 1e-3) for e, b in zip(ends, base)):3}, lower {sum(e < 0.99 * b and b > 1e-3 for e, b in zip(ends, base)):3}" if base else ""
    print(f"   {what:58} runs {sum(runs) / len(ends):7.0f}  middle {statistics.median(ends):8.4f}  mean {sum(ends) / len(ends):8.4f}  worst {max(ends):8.4f}{more}", flush=True)


with concurrent.futures.ThreadPoolExecutor(24) as pool:
    for name in ("miller12", "folded22"):
        ds = decks(name, 20)
        long = SET.replace("itropt=100", "itropt=400")
        one = list(pool.map(run, [(d, long, {"BR_SHIFT": "0.5"}) for d in ds]))
        four = list(pool.map(run, [(d, SET, {"BR_SHIFT": s}) for d in ds for s in ("0.5", "0.75", "0", "0.25")]))
        four = [four[4 * k:4 * k + 4] for k in range(len(ds))]
        print(f"{name}: the named problem and {len(ds) - 1} drawn")
        base = [r[-1][1] for r in one]
        say("one climb, 400 rounds at the most", base, [r[-1][0] for r in one])
        say("four spreads, 100 rounds each at the most", [min(r[-1][1] for r in f) for f in four], [sum(r[-1][0] for r in f) for f in four], base)
        say("four spreads with the runs of the one", [min(upto(r, o[-1][0] / 4) for r in f) for f, o in zip(four, one)], [o[-1][0] for o in one], base)
        two = [f[:2] for f in four]
        say("two spreads with the runs of the one", [min(upto(r, o[-1][0] / 2) for r in f) for f, o in zip(two, one)], [o[-1][0] for o in one], base)
    for name, count in (("miller5", 40), ("miller12", 83), ("folded22", 20)):
        ds = decks(name, count)
        print(f"{name}: the end, {len(ds)} problems")
        base = None
        for itropt, relin, relout, little in ((100, "1e-5", "1e-6", 1), (100, "1e-3", "1e-3", 1), (100, "1e-3", "1e-4", 1), (100, "1e-3", "1e-5", 1), (100, "1e-3", "1e-6", 1), (100, "1e-3", "1e-3", 2), (100, "1e-3", "1e-3", 3),
                                              (20, "1e-3", "1e-3", 1), (20, "1e-3", "1e-6", 1), (400, "1e-3", "1e-6", 1), (400, "1e-3", "1e-3", 2),
                                              (40, "1e-3", "1e-4", 1), (400, "1e-3", "1e-4", 1), (100, "1e-4", "1e-4", 1), (400, "1e-4", "1e-4", 1), (20, "1e-3", "1e-3", 2)):
            found = list(pool.map(run, [(d, f".model how opt itropt={itropt} relin={relin} relout={relout}", {"BR_LITTLE": str(little)}) for d in ds]))
            ends = [r[-1][1] for r in found]
            base = base or ends
            say(f"itropt={itropt} relin={relin} relout={relout}" + (f", {little} rounds in a row" if little > 1 else "") + (" (nothing set)" if (itropt, relout, little) == (20, "1e-3", 1) else ""), ends, [r[-1][0] for r in found], base)
