"""The raw loop over the five sizes of opamp.cir, in our program and in ngspice, and the best size.

    python3 sizing.py loop 10 [threads]     every combination of 10 values each in ours: seconds, best sizes, front
    python3 sizing.py ngspice 5 [way] [n]   the same loop in ngspice, one of its WAYS, cut over n processes
    python3 sizing.py compare 5             both at the same sizes: greatest differences
    python3 sizing.py truth 7               finer and finer grids around the best few of a grid: the best size there is
    python3 sizing.py starts 20 [4]         a second method: damped Gauss-Newton from that many random sizes, and finer grids from
                                            [4] of the places where it stopped, the best to the worst: basins, or one valley?
    python3 sizing.py spread SLACK w1 l1 w6 cc ibias   how far sizes and measures may lie from that best for SLACK of score: best.json for suite.py
    python3 sizing.py check                 the score against numbers worked out by hand, and one size against ngspice

CIRCUIT and NGSPICE name the two programs (defaults: this machine's), WORK the folder for decks and answers.
"""
import itertools, json, math, os, pathlib, re, resource, subprocess, sys, tempfile, time

HERE = pathlib.Path(__file__).resolve().parent
OURS = os.environ.get("CIRCUIT", str(HERE.parents[2] / "bin/main-all/circuit-spice"))
NGSPICE = os.environ.get("NGSPICE", str(HERE.parents[2] / "ng47/oracle/ng/bin/ngspice"))
WORK = pathlib.Path(os.environ.get("WORK") or tempfile.mkdtemp(prefix="sizing-"))

# The sizes and their ranges (README.md says why).
RANGE = {"w1": (10e-6, 400e-6), "l1": (0.18e-6, 2e-6), "w6": (5e-6, 200e-6), "cc": (0.25e-12, 5e-12), "ibias": (2e-6, 50e-6)}
SIZES = list(RANGE)
# measure, the side that is asked for, goal, weight: the cards of optimize.cir
GOALS = [("gain", ">", 80, 4), ("fu", ">", 50e6, 1), ("pm", ">", 61, 20), ("nin", "<", 40e-9, 1), ("isup", "<", 295e-6, 20)]
PAIRS = {"s1": ("t", "d1"), "s2": ("t", "d2"), "s4": ("d2", None), "s5": (1.8, "t"), "s6": ("out", None), "s7": (1.8, "out")}
SHOWN = SIZES + ["gain", "fu", "pm", "nin", "isup", "room"]


def score(row):
    """HSPICE's and ESpice's: the sum of (weight (goal - result) / goal)^2 over the goals that do not hold."""
    total = 0.0
    for name, side, goal, weight in GOALS:
        result = row[name]
        if result != result:
            return math.inf
        if (result < goal) == (side == ">"):
            total += (weight * (goal - result) / goal) ** 2
    return total


def allowed(row):
    """The conditions as asked for: 60 degrees, 300 uA, and every transistor saturated."""
    return row["pm"] >= 60 and row["isup"] <= 300e-6 and row["room"] > 0


def geometric(n):
    return {k: [a * (b / a) ** (i / (n - 1)) for i in range(n)] for k, (a, b) in RANGE.items()}


def every(axes):
    """All combinations, the first size slowest."""
    return [dict(zip(axes, sizes)) for sizes in itertools.product(*axes.values())]


def finish(points, columns):
    """Columns of N numbers to N rows, with the least room any transistor has above its saturation voltage."""
    short = {k: len(v) for k, v in columns.items() if len(v) != len(points)}
    assert not short, f"{len(points)} sizes, but {short}: see {WORK}"
    level = lambda row, what: what if isinstance(what, float) else 0 if what is None else row[what]
    rows = []
    for sizes, values in zip(points, zip(*columns.values())):
        row = sizes | dict(zip(columns, values))
        row["room"] = min(level(row, high) - level(row, low) - row[s] for s, (high, low) in PAIRS.items())
        row["score"] = score(row)
        rows.append(row)
    return rows


def timed(command, out, **more):
    before, start = resource.getrusage(resource.RUSAGE_CHILDREN), time.perf_counter()
    with open(out, "w") as file:
        done = subprocess.run(command, cwd=WORK, stdout=file, stderr=subprocess.STDOUT, **more)
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    assert done.returncode == 0, open(out).read()[-600:]
    return time.perf_counter() - start, after.ru_utime + after.ru_stime - before.ru_utime - before.ru_stime


def ours(axes, *arguments):
    """One deck with a .step card a size: its rows, wall and processor seconds of the program alone."""
    return run({k: " ".join("%.12g" % x for x in v) for k, v in axes.items()}, every(axes), *arguments)


def run(lists, points, *arguments):
    """The deck whose .step cards hold `lists`, which make `points` in this order."""
    saved = "i(vdd) v(t) v(d1) v(d2) v(out) inoise_spectrum " + " ".join(f"@m{s[1]}[vdsat]" for s in PAIRS)
    asks = f""".op
.ac dec 20 10 1g
.noise v(out) vin lin 1 10k 10k
.save {saved}
.meas ac gain find vdb(out) at=10
.meas ac fu when vdb(out)=0 fall=1
.meas ac pm find vp(out) when vdb(out)=0 fall=1
"""
    steps = "".join(f".step param {k} list {v}\n" for k, v in lists.items())
    (WORK / "loop.cir").write_text((HERE / "opamp.cir").read_text() + asks + steps + ".end\n")
    seconds = timed([OURS, "loop.cir", *arguments], WORK / "loop.txt")
    found = {}
    for name, value in re.findall(r"^ *([\w@()\[\]]+) +(?:= +)?(-?\d\.\d+e[-+]?\d+|failed)\b", (WORK / "loop.txt").read_text(), re.M):
        found.setdefault(name, []).append(math.nan if value == "failed" else float(value))
    columns = {k: found[k] for k in ("gain", "fu")}
    columns["pm"] = [math.degrees(x) for x in found["pm"]]
    columns["nin"] = found["inoise_spectrum"]
    columns["isup"] = [-x for x in found["i(vdd)"]]
    columns.update({k: found[f"v({k})"] for k in ("t", "d1", "d2", "out")})
    columns.update({s: found[f"@m{s[1]}[vdsat]"] for s in PAIRS})
    return finish(points, columns), seconds


ALTER = {"w1": ["@m1[w] = {}", "@m2[w] = {}"], "l1": [f"@m{k}[l] = {{}}" for k in (1, 2, 3, 4)], "w6": ["@m6[w] = {}", "@m7[w] = 2*{}"],
         "cc": ["cc = {}"], "ibias": ["iref = {}"]}
# How an experienced user would write the body of the loop. `three`: an analysis for each thing. `two`: an .ac starts from an operating
# point of its own and leaves the transistors at it, so the .op is saved and the supply current is added up from three of them.
# `klu`: `two` with the other matrix solver. `reset`: the sizes as parameters, the circuit built anew at each.
WAYS = ("three", "two", "klu", "reset")


def control(axes, way, first, last):
    """The deck of ngspice for the combinations whose first size is number first..last-1 of its axis."""
    count = (last - first) * math.prod(len(v) for v in list(axes.values())[1:])
    kept = ["gain", "fu", "pm", "nin", "isup", "t", "d1", "d2", "out", *PAIRS]
    lines = ["set num_threads=1", "option klu" if way == "klu" else "", f"let n = 0"]
    lines += [f"let {k}s = vector({count + 1})" for k in kept]  # one more: a vector of one is printed in another form
    for k, v in axes.items():
        lines += [f"compose {k}v values {' '.join('%.12g' % x for x in v)}"]
    for depth, k in enumerate(SIZES):
        a, b = (first, last) if depth == 0 else (0, len(axes[k]))
        lines += [f"let i{depth} = {a}", f"while i{depth} < {b}", f"let {k} = {k}v[i{depth}]"]
        if way == "reset":
            lines += [f"alterparam {k} = $&{k}"]
        else:
            lines += ["alter " + a.format(f"const.{k}") for a in ALTER[k]]
    lines += ["reset"] if way == "reset" else ["let rzv = 1/(3e6*ibias*w6)", "alter rz = const.rzv"]
    keep = lambda name, what: f"let const.{name}s[const.n] = {what}"
    transistors = [keep(s, f"@m{s[1]}[vdsat]") for s in PAIRS]
    if way in ("three", "reset"):
        lines += ["op", keep("isup", "-i(vdd)"), *[keep(v, f"v({v})") for v in ("t", "d1", "d2", "out")], *transistors]
    lines += ["ac dec 20 10 1g", "meas ac g1 find vdb(out) at=10", "meas ac f1 when vdb(out)=0 fall=1", "meas ac p1 find vp(out) when vdb(out)=0 fall=1",
              keep("gain", "g1"), keep("fu", "f1"), keep("pm", "p1")]
    if way in ("two", "klu"):
        lines += [keep("isup", "@m5[id]+@m7[id]+@m8[id]"), *transistors]
        lines += [keep("t", "1.8-@m5[vds]"), keep("d1", "@m3[vds]"), keep("d2", "@m4[vds]"), keep("out", "@m6[vds]")]
    lines += ["noise v(out) vin lin 1 10k 10k", keep("nin", "inoise_spectrum[0]"), "destroy all", "setplot const", "let n = n+1"]
    for depth in reversed(range(len(SIZES))):
        lines += [f"let i{depth} = i{depth}+1", "end"]
    lines += ["set width=2000", "set nobreak", "set numdgt=10", f"print {' '.join(k + 's' for k in kept)} > part{first}.data", "quit"]
    # What is not saved is asked of the transistor itself, as it stands; saved, an .ac gives it 161 times.
    saved = "v(out) inoise_spectrum" + (" v(t) v(d1) v(d2) i(vdd)" if way in ("three", "reset") else "")
    return (HERE / "opamp.cir").read_text() + f".save {saved}\n.control\n" + "\n".join(filter(None, lines)) + "\n.endc\n.end\n", kept


def ngspice(axes, way="two", processes=1):
    """The same rows from ngspice, the first size's values cut over `processes`; seconds as of ours()."""
    whole = len(axes["w1"])
    cuts = [whole * p // processes for p in range(processes + 1)]
    parts = [(a, b) for a, b in zip(cuts, cuts[1:]) if b > a]
    for a, b in parts:
        deck, kept = control(axes, way, a, b)
        (WORK / f"part{a}.cir").write_text(deck)
    line = " ".join(f"'{NGSPICE}' -b part{a}.cir > part{a}.txt 2>&1 &" for a, _ in parts) + " wait"
    seconds = timed(["sh", "-c", line], WORK / "ngspice.txt")
    columns = {k: [] for k in kept}
    for a, _ in parts:
        table = [row.split()[1:] for row in (WORK / f"part{a}.data").read_text().splitlines() if row[:1].isdigit()]
        for row in table[:-1]:
            for k, value in zip(kept, row):
                columns[k].append(float(value))
    columns["pm"] = [math.degrees(x) for x in columns["pm"]]
    return finish(every(axes), columns), seconds


def show(rows):
    print("score   " + " ".join(f"{k:>9}" for k in SHOWN))
    for r in rows:
        print(f"{r['score']:.5f} " + " ".join(f"{r[k]:9.4g}" for k in SHOWN))


def front(rows):
    """The sizes no other allowed one beats in gain, noise and bandwidth at once, by falling bandwidth."""
    kept = []
    for r in sorted(filter(allowed, rows), key=lambda r: (-r["fu"], -r["gain"], r["nin"])):
        if not any(k["gain"] >= r["gain"] and k["nin"] <= r["nin"] for k in kept):
            kept.append(r)
    return kept


def along(best, ratio, count):
    """A grid laid along the valley: w1, l1 and w6 by themselves, ibias about the value that keeps the supply current as they move, and
    cc about the one that keeps the phase margin. Both conditions are stiff, and a grid along the axes stands still beside them."""
    slope = {}
    for k in SIZES:
        low, high = ours({n: [best[n] * f for f in ((0.997, 1.003) if n == k else (1,))] for n in SIZES})[0]
        slope[k] = [math.log(high["isup"] / low["isup"]), high["pm"] - low["pm"]]
    held = {"ibias": {k: -slope[k][0] / slope["ibias"][0] for k in ("w1", "l1", "w6")},
            "cc": {k: -slope[k][1] / slope["cc"][1] for k in ("w1", "l1", "w6", "ibias")}}
    steps = {k: [ratio[k] ** (j / (count[k] // 2)) for j in range(-(count[k] // 2), count[k] // 2 + 1)] for k in SIZES}
    lists = {k: " ".join("%.12g" % (best[k] * f) for f in steps[k]) for k in ("w1", "l1", "w6")}
    for k in ("ibias", "cc"):
        follow = "*".join(f"pow({n}/{best[n]:.12g},{e:.9g})" for n, e in held[k].items())
        lists[k] = " ".join(f"{{{best[k] * f:.12g}*{follow}}}" for f in steps[k])
    points = every({k: steps[k] for k in lists})
    places = [dict(p) for p in points]
    for p in points:
        for k in ("w1", "l1", "w6"):
            p[k] *= best[k]
        for k in ("ibias", "cc"):
            p[k] *= best[k] * math.prod((p[n] / best[n]) ** e for n, e in held[k].items())
    rows, _ = run(lists, points)
    return [r | {"at": at} for r, at in zip(rows, places) if all(a <= r[k] <= b for k, (a, b) in RANGE.items())]


FLOOR = {"w1": 1.004, "l1": 1.004, "w6": 1.004, "cc": 1.001, "ibias": 1.0003}  # the finest grid: 1e-5 of score or less a step


def refine(best):
    """Five values a size around the best so far; a size whose best value is the middle one is looked at closer, one at the rim wider: (row, circuits)."""
    ratio, circuits = {"w1": 1.3, "l1": 1.2, "w6": 1.3, "cc": 1.05, "ibias": 1.01}, 0
    for _ in range(60):
        rows = along(best, ratio, dict.fromkeys(SIZES, 5))
        circuits += len(rows) + 10
        found = min(rows, key=lambda r: r["score"])
        gain, best = best["score"] - found["score"], min(best, found, key=lambda r: r["score"])
        for k in SIZES:
            off = abs(math.log(found["at"][k]) / math.log(ratio[k]))
            ratio[k] = max(FLOOR[k], ratio[k] ** (1.5 if off > 0.9 else 0.8 if off > 0.4 else 0.5))
        if ratio == FLOOR and gain < 1e-6:
            break
    return best, circuits


def solve(matrix, right):
    """Gauss's elimination with pivots, for the five by five of descend()."""
    rows = [list(m) + [r] for m, r in zip(matrix, right)]
    for c in range(len(rows)):
        pivot = max(range(c, len(rows)), key=lambda r: abs(rows[r][c]))
        rows[c], rows[pivot] = rows[pivot], rows[c]
        rows[c] = [x / rows[c][c] for x in rows[c]]
        rows = [r if i == c else [x - r[c] * y for x, y in zip(r, rows[c])] for i, r in enumerate(rows)]
    return [r[-1] for r in rows]


def descend(x):
    """Damped Gauss-Newton on the terms of the score, the sizes as shares of their ranges' logarithms: (row, circuits)."""
    circuits = 0

    def look(x):
        nonlocal circuits
        circuits += 1
        row = ours({k: [a * (b / a) ** share] for (k, (a, b)), share in zip(RANGE.items(), x)}, "threads=1")[0][0]
        return row, [w * (g - row[k]) / g if (row[k] < g) == (side == ">") else 0.0 for k, side, g, w in GOALS]

    (row, terms), damping = look(x), 1e-2
    for _ in range(60):
        slopes = []
        for i in range(5):
            step = 1e-3 if x[i] < 0.5 else -1e-3
            slopes.append([(new - old) / step for new, old in zip(look(x[:i] + [x[i] + step] + x[i + 1:])[1], terms)])
        pull = [sum(s * t for s, t in zip(slope, terms)) for slope in slopes]
        square = [[sum(s * t for s, t in zip(p, q)) for q in slopes] for p in slopes]
        before = row["score"]
        while damping < 1e6:
            move = solve([[v + damping * (i == j) for j, v in enumerate(line)] for i, line in enumerate(square)], pull)
            free = [min(1, max(0, a - b)) for a, b in zip(x, move)]
            tried, new = look(free)
            if tried["score"] < row["score"]:
                x, row, terms, damping = free, tried, new, damping / 5
                break
            damping *= 4
        if before - row["score"] < 1e-7:
            break
    return row, circuits


def spread(sizes, slack):
    """The best size's neighbours along the valley whose score is within `slack` of it: the furthest each size and measure lies from the best."""
    best, _ = refine(ours({k: [v] for k, v in zip(SIZES, sizes)})[0][0])
    names, ratio = SIZES + ["gain", "fu", "pm", "nin", "isup"], {"w1": 1.03, "l1": 1.03, "w6": 1.03, "cc": 1.005, "ibias": 1.0005}
    while True:  # wider where a good one lies on the rim
        near = [r for r in along(best, ratio, dict.fromkeys(SIZES, 7)) if r["score"] <= best["score"] + slack]
        wide = [k for k in SIZES if any(abs(math.log(r["at"][k]) / math.log(ratio[k])) > 0.9 for r in near)]
        if not wide:
            break
        ratio.update({k: ratio[k] ** 1.4 for k in wide})
    far = {k: max(abs(r[k] / best[k] - 1) for r in near) for k in names}
    print(f"{len(near)} of {7**5} neighbours within {slack} of the score")
    show([best])
    print("        " + " ".join(f"{100 * far[k]:8.2f}%" for k in names))
    return best, far


def main(what, *more):
    if what == "check":
        by_hand = {"gain": 76, "fu": 40e6, "pm": 62, "nin": 44e-9, "isup": 280e-6}
        assert abs(score(by_hand) - (0.2**2 + 0.2**2 + 0.1**2)) < 1e-12  # 4 dB of 80 four times, 10 MHz of 50, 4 nV of 40
        assert abs(score(by_hand | {"pm": 54.9}) - score(by_hand) - 4) < 1e-9  # a tenth of 61 degrees, twenty times
        axes = {"w1": [40e-6], "l1": [0.5e-6], "w6": [40e-6], "cc": [1.5e-12], "ibias": [10e-6]}
        a, b = ours(axes)[0][0], ngspice(axes, "three")[0][0]
        show([a, b])
        assert abs(a["score"] - b["score"]) < 1e-4
        return
    if what == "starts":
        import random
        dice = random.Random(1)
        ends = sorted((descend([dice.random() for _ in SIZES]) for _ in range(int(more[0]))), key=lambda e: e[0]["score"])
        show([row for row, _ in ends])
        print("circuits:", *(count for _, count in ends), flush=True)
        wanted = int(more[1]) if len(more) > 1 else 0
        for i in range(wanted):
            stopped = ends[(i + 1) * (len(ends) - 1) // wanted][0]
            best, circuits = refine(stopped)
            print(f"from {stopped['score']:.4f}, {circuits} circuits:")
            show([best])
            sys.stdout.flush()
        return
    if what == "spread":
        best, far = spread(list(map(float, more[1:])), float(more[0]))
        value = lambda k: math.radians(best[k]) if k == "pm" else best[k]
        limit = lambda x: float("%.2g" % (1.25 * x + 1e-3))
        checks = [{"kind": "measure", "name": k, "value": float("%.6g" % value(k)), "rtol": limit(far[k]), "atol": 0} for k in far]
        (WORK / "best.json").write_text(json.dumps({"checks": checks, "score": best["score"], "slack": float(more[0])}, indent=1))
        return
    n = int(more[0])
    axes = geometric(n)
    if what == "loop":
        rows, (wall, processor) = ours(axes, *[f"threads={t}" for t in more[1:]])
        good = [r for r in rows if allowed(r)]
        print(f"{len(rows)} sizes, {wall:.2f} s, {processor:.2f} s of processor; allowed {len(good)}, a transistor out of saturation in {sum(r['room'] <= 0 for r in rows)}")
        show(sorted(rows, key=lambda r: r["score"])[:8])
        edge = front(rows)
        with open(HERE / f"front-{n}.tsv", "w") as file:
            file.write("\t".join(["score"] + SHOWN) + "\n")
            file.writelines("\t".join("%.5g" % r[k] for k in ["score"] + SHOWN) + "\n" for r in edge)
        print(f"front of {len(edge)} sizes: front-{n}.tsv")
    elif what == "ngspice":
        way, processes = more[1] if len(more) > 1 else "two", int(more[2]) if len(more) > 2 else 1
        rows, (wall, processor) = ngspice(axes, way, processes)
        print(f"{way}, {processes} processes: {len(rows)} sizes, {wall:.2f} s, {processor:.2f} s of processor")
        show(sorted(rows, key=lambda r: r["score"])[:3])
    elif what == "compare":
        a, b = ours(axes)[0], ngspice(axes, "three", 8)[0]
        for k in ("gain", "fu", "pm", "nin", "isup", "room", "score"):
            off = [abs(x[k] - y[k]) / (1 if k in ("gain", "pm", "room", "score") else abs(y[k])) for x, y in zip(a, b)]
            worst = max(range(len(off)), key=off.__getitem__)
            print(f"{k:6} greatest difference {off[worst]:.2e}, median {sorted(off)[len(off) // 2]:.2e}  at " + " ".join(f"{s}={a[worst][s]:.4g}" for s in SIZES))
    elif what == "truth":
        rows, _ = ours(axes)
        place = {tuple(axes[k].index(r[k]) for k in SIZES): r for r in rows}
        around = [d for d in itertools.product((-1, 0, 1), repeat=5) if any(d)]
        least = [r for at, r in place.items() if all(place[to]["score"] >= r["score"] for d in around if (to := tuple(map(sum, zip(at, d)))) in place)]
        print(f"{len(rows)} sizes; {len(least)} of them no worse than all their neighbours")
        for start in sorted(least, key=lambda r: r["score"])[:12]:
            best, circuits = refine(start)
            print(f"from {start['score']:.4f}, {circuits} circuits:", flush=True)
            show([best])


if __name__ == "__main__":
    main(*sys.argv[1:] or sys.exit(__doc__))
