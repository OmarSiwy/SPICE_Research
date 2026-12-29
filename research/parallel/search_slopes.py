"""How far a search's slopes are off, and by what.

    python3 search_slopes.py <circuit-spice of 42e73a36 with search_slopes.diff> <deck of searches.py>...

The patch has the program print each point of a search and what was measured there (BR_SHOW), and takes the start at the point's own operating point out
(BR_OFF): then it runs as main has since KR18. Of each deck the points of rounds 1, 3, 6, 12, 24 and 48 and of the last one are taken, all four ways.
The oracle is the deck at each point by itself with tolerances a millionth as large: a central difference over a ten-thousandth either way, 200 frequencies a
decade. An error is a share of the largest slope that its measure has at that point, by any size: what turns the way. It is cut in three:
    step     the difference over a thousandth to one side against the central one, both at the small tolerances and 20 frequencies a decade
    rest     the program's own difference against that one: its operating points' tolerance
    line     the central difference at 20 frequencies a decade against 200: a crossing on a straight line between two of them
SIDE says how many runs go at once; OUT names a file for a row a slope.
"""
import concurrent.futures, math, os, re, subprocess, sys, tempfile

P, *DECKS = sys.argv[1:]
SIDE, ROUNDS = int(os.environ.get("SIDE", "12")), (1, 3, 6, 12, 24, 48)
MEASURES = ("gain", "fu", "pm", "nin", "isup")
TIGHT = ".option reltol=1e-9 vntol=1e-12 abstol=1e-18\n"
out = open(os.environ["OUT"], "w") if "OUT" in os.environ else None


def shown(deck):
    """Round and place to the point and its measures, as the program has them."""
    with tempfile.TemporaryDirectory() as t:
        told = subprocess.run([P, deck, "threads=1", f"out={t}/x"], capture_output=True, text=True, env=dict(os.environ, BR_SHOW="1", BR_OFF="1")).stderr
    rows = {}
    for line in told.split("\n"):
        if line.startswith("AT "):
            a, b = line[3:].split("|")
            g, k, *x = a.split()
            rows[int(g), int(k)] = [float(v) for v in x], [float(v) for v in b.split()]
    return rows


def alone(text, names, x, a_decade):
    for name, value in zip(names, x):
        text = re.sub(rf"\.param {name}=opt1\([^)]*\)", f".param {name}={value!r}", text)
    text = text.replace(" sweep optimize=opt1 results=gain,fu,pm,nin,isup model=how", "").replace(".ac dec 20 ", f".ac dec {a_decade} ")
    text = re.sub(r" goal [<>] \S+ weight=\S+", "", text).replace(".end\n", TIGHT + ".mc 1\n.end\n")
    with tempfile.TemporaryDirectory() as t:
        open(f"{t}/d.cir", "w").write(text)
        subprocess.run([P, "d.cir", "threads=1", "format=csv", "out=o"], cwd=t, capture_output=True, text=True)
        try:
            names, values = [line.split(",") for line in open(f"{t}/o").read().split("\n")[:2]]
            found = dict(zip(names, map(float, values)))
            return [found.get(m, math.nan) for m in MEASURES]
        except (OSError, ValueError):
            return [math.nan] * 5


def of(values, share):
    values = sorted(v for v in values if v == v)
    return values[min(len(values) - 1, int(share * len(values)))] if values else math.nan


all_rows = {}
with concurrent.futures.ThreadPoolExecutor(SIDE) as pool:
    for deck in DECKS:
        text, rows = open(deck).read(), shown(deck)
        names = re.findall(r"\.param (\w+)=opt1", text)
        n, last = len(names), max(g for g, _ in rows)
        points = [(g, k) for g, k in sorted(rows) if k % (n + 1) == 0 and (g in ROUNDS or g == last)]
        h = 1e-4
        wanted = {}
        for g, k in points:
            x = rows[g, k][0]
            for j in range(-1, n):
                wanted[g, k, j, "one"] = rows[g, k + 1 + j][0], 20
            for j in range(n):
                for way in (1, -1):
                    beside = x[:j] + [x[j] * math.exp(way * h)] + x[j + 1:]
                    wanted[g, k, j, way] = beside, 20
                    wanted[g, k, j, 10 * way] = beside, 200
        told = dict(zip(wanted, pool.map(lambda one: alone(text, names, *one), wanted.values())))
        for g, k in points:
            for m, measure in enumerate(MEASURES):
                here = rows[g, k][1][m]
                parts = []
                for j in range(n):
                    by = math.log(rows[g, k + 1 + j][0][j] / rows[g, k][0][j])
                    own = (rows[g, k + 1 + j][1][m] - here) / by
                    one = (told[g, k, j, "one"][m] - told[g, k, -1, "one"][m]) / by
                    middle, fine = ((told[g, k, j, s][m] - told[g, k, j, -s][m]) / (2 * h) for s in (1, 10))
                    parts.append((fine, own - fine, one - middle, own - one, middle - fine))
                largest = max((abs(p[0]) for p in parts if p[0] == p[0]), default=math.nan)
                for name, p in zip(names, parts):
                    row = [abs(v) / largest if largest else math.nan for v in p[1:]]
                    all_rows.setdefault((n, measure), []).append(row)
                    if out: print(os.path.basename(deck), g, k // (n + 1), name, measure, f"{p[0]:.4e}", *(f"{v:.2e}" for v in row), sep="\t", file=out)
print(f"{'sizes':>5} {'measure':8} {'slopes':>6}  " + "  ".join(f"{w + ': median, 95%, worst':>30}" for w in ("whole", "step", "rest", "line")))
for (n, measure), rows in sorted(all_rows.items()):
    print(f"{n:5} {measure:8} {len(rows):6}  " + "  ".join("%9.1e %9.1e %9.1e " % tuple(of([r[c] for r in rows], s) for s in (0.5, 0.95, 1)) for c in range(4)))
