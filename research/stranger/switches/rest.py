"""Where switches rest, and whether every analysis that starts there has them so. No simulator is the judge: each switch is replaced
by its ron or its roff, in every combination, and a combination is a point of rest if every control then stands on its side,
closed above vt-|vh| and open below vt+|vh|. Then each analysis of the deck against the same deck with those resistors.
OURS=<circuit-spice> [BEFORE=<circuit-spice of main>] rest.py [first seed] [last seed]     drawn circuits of 1 to 3 switches, S and W
Exit 1: a point with a switch on the wrong side ("false"), or an analysis that differs from the resistors ("analysis").
ngspice cannot judge: its small signals open every switch that is closed (swload.c, MODEINITSMSIG)."""
import collections, itertools, os, random, re, struct, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
OURS, BEFORE = os.environ.get("OURS"), os.environ.get("BEFORE")
SCALE = {"": 1, "k": 1e3, "meg": 1e6, "m": 1e-3, "u": 1e-6, "n": 1e-9, "p": 1e-12, "g": 1e9}
ANALYSES = {"ac": ".ac dec 2 10 1meg", "tf": ".tf v({o}) v1", "noise": ".noise v({o}) v1 dec 1 10 1meg", "sens": ".sens v({o})", "pz": ".pz v({o}) v1", "tran": ".tran 20u 1m"}


def raw(path):
    """[(plot, {column: values, "#": the axis})] of a binary raw file."""
    data, plots, at = open(path, "rb").read(), [], 0
    while (start := data.find(b"Plotname:", at)) >= 0:
        body = data.index(b"Binary:\n", start) + 8
        head = data[start:body].decode()
        names = [line.split("\t")[2].lower() for line in head.splitlines() if line.startswith("\t")]
        parts, rows = 2 if re.search("Flags:.*complex", head) else 1, int(re.search(r"No. Points:\s*(\d+)", head)[1])
        width = parts * len(names)
        v = struct.unpack(f"<{width * rows}d", data[body:body + 8 * width * rows])
        at = body + 8 * width * rows
        columns = {n: [v[i * width + j] if parts == 1 else complex(v[i * width + 2 * j], v[i * width + 2 * j + 1]) for i in range(rows)] for j, n in enumerate(names)}
        columns["#"] = columns[names[0]]
        plots.append((head.splitlines()[0][10:].strip(), columns))
    return plots


def run(text, program=None):
    """(status, what it said, plots) of one deck."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as there:
        open(there + "/d.cir", "w").write(text)
        try: p = subprocess.run([program or OURS, "d.cir", "out=o.raw", "format=raw"], cwd=there, capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired: return "no end", "", []
        out = there + "/o.raw"
        return p.returncode, p.stdout + p.stderr, raw(out) if os.path.exists(out) and os.path.getsize(out) else []


def number(s):
    m = re.match(r"([-+]?[\d.]+(?:e[-+]?\d+)?)(meg|[a-z])?", s, re.I)
    return float(m[1]) * SCALE[(m[2] or "").lower()]


def switches(cards):
    """(line, name, a, b, its control, vt, |vh|, ron, roff) of each S and W."""
    models = {m[1]: {k.lower(): number(v) for k, v in re.findall(r"(\w+)\s*=\s*([-+\w.]+)", m[2])} for m in re.finditer(r"(?im)^\.model\s+(\S+)\s+c?sw\s*\((.*)\)", cards)}
    found = []
    for line in cards.splitlines():
        w = line.split()
        if not w or w[0][0].lower() not in "sw": continue
        volts = w[0][0].lower() == "s"
        p = models[w[5] if volts else w[4]]
        found.append((line, *w[:3], tuple(w[3:5]) if volts else (w[3],), p.get("vt", p.get("it", 0)), abs(p.get("vh", p.get("ih", 0))), p.get("ron", 1), p.get("roff", 1e12)))
    return found


def fixed(cards, closed):
    for s, on in zip(switches(cards), closed): cards = cards.replace(s[0], f"r_{s[1]} {s[2]} {s[3]} {s[7] if on else s[8]!r}", 1)
    return cards


def control(plot, s, i=-1):
    at = lambda n: 0 if n == "0" else plot[f"v({n})"][i]
    return at(s[4][0]) - at(s[4][1]) if len(s[4]) == 2 else plot[f"i({s[4][0]})"][i]


def holds(s, on, x, margin=0): return x > s[5] - s[6] + margin if on else x < s[5] + s[6] - margin


def deck(cards, card): return "t\n" + cards.strip("\n") + "\n.option reltol=1e-8 vntol=1e-9 abstol=1e-14\n" + card + "\n.end\n"


def near(x, y, relative, absolute): return abs(x - y) <= relative * max(abs(x), abs(y)) + absolute


def apart(ours, truth, relative=1e-6, absolute=1e-12):
    """The worst difference of the columns both have, in words, or nothing. A switch's own noise is not a resistor's by name."""
    if len(ours["#"]) != len(truth["#"]): return f"{len(ours['#'])} points for {len(truth['#'])}"
    worst = ("", 0)
    for k in truth:
        if k == "#" or k not in ours or "thermal" in k or re.match(r"onoise_(s|w|r_)", k): continue
        for i, (x, y) in enumerate(zip(ours[k], truth[k])):
            if x != x or y != y: return f"{k} is no number"
            if not near(x, y, relative, absolute) and (far := abs(x - y) / max(abs(x), abs(y))) > worst[1]: worst = (f"{k}[{i}] {x:.6g} for {y:.6g}", far)
    return worst[0]


def rests(cards):
    """Every point of rest there is: [(which switches are closed, the plot)]."""
    S, points = switches(cards), []
    for closed in itertools.product((0, 1), repeat=len(S)):
        status, _, plots = run(deck(fixed(cards, closed), ".op"))
        if status == 0 and plots and all(holds(s, on, control(plots[0][1], s)) for s, on in zip(S, closed)): points.append((closed, plots[0][1]))
    return points


def along(ours, truth):
    """The same for a transient, whose two runs have points of their own."""
    import bisect
    T = ours["#"]
    for k in (k for k in truth if k.startswith("v(") and k in ours):
        for t, y in zip(truth["#"], truth[k]):
            j = min(max(bisect.bisect_left(T, t), 1), len(T) - 1)
            x = ours[k][j - 1] + (ours[k][j] - ours[k][j - 1]) * (t - T[j - 1]) / ((T[j] - T[j - 1]) or 1)
            if not near(x, y, 2e-3, 1e-6): return f"{k} at {t:.3g}: {x:.6g} for {y:.6g}"
    return ""


def roots(plots): return sorted((plots[0][1][k][0] for k in plots[0][1] if k.startswith(("pole", "zero"))), key=lambda z: (complex(z).real, complex(z).imag))


def judge(cards, node="n", extra="", analyses=ANALYSES):
    """(verdict, words, closed, is one closed inside its band): right, false, analysis, or none (no point found)."""
    S, points = switches(cards), rests(cards)
    status, said, plots = run(deck(cards, extra + ".op"))
    if status != 0 or not plots: return "none", f"by hand {[q for q, _ in points]}", None, False
    here = plots[0][1]
    ways = [q for q, p in points if not apart(here, p, 1e-5, 1e-9)]
    if not ways: return "false", f"by hand {[q for q, _ in points]}, here " + " ".join(f"{k}={v[0]:.4g}" for k, v in here.items() if k.startswith("v(")) + ("" if "warning" in said else ", no word"), None, False
    # A switch between two nodes of one voltage rests there open and closed; the analyses tell which it is.
    tried = [(differs(cards, S, closed, node, extra, analyses), closed) for closed in ways]
    wrong, closed = min(tried, key=lambda t: len(t[0]))
    return "analysis" if wrong else "right", "; ".join(wrong), closed, any(on and abs(control(here, s) - s[5]) <= s[6] for s, on in zip(S, closed))


def differs(cards, S, closed, node, extra, analyses):
    """The analyses that are not those of the resistors, in words."""
    wrong = []
    for name in analyses:
        card = ANALYSES[name].format(o=node)
        ours, truth = run(deck(cards, extra + card)), run(deck(fixed(cards, closed), card))
        if truth[0] != 0 or not truth[2]: continue
        if ours[0] != 0 or not ours[2]: wrong.append(f"{name} stops")
        elif name == "pz":
            a, b = roots(ours[2]), roots(truth[2])
            if len(a) != len(b) or not all(near(x, y, 1e-5, 1e-3) for x, y in zip(a, b)): wrong.append(f"pz {a[:3]} for {b[:3]}")
        elif name == "tran":
            T = truth[2][0][1]  # a run in which a switch would turn has no resistor to be held against
            if all(holds(s, on, control(T, s, i), 1e-6) for s, on in zip(S, closed) for i in range(len(T["#"]))) and (w := along(ours[2][0][1], T)): wrong.append(f"tran {w}")
        elif w := apart(ours[2][0][1], truth[2][0][1]): wrong.append(f"{name} {w}")
    return wrong


def draw(seed):
    """Cards, the last node, and at times a .nodeset: resistors and capacitors at random, switches by their own volts, others' or a current."""
    r = random.Random(seed)
    n, f = r.randint(2, 4), lambda a, b: float(f"{r.uniform(a, b):.4g}")
    N = [f"n{i}" for i in range(n)]
    L = [f"v1 s 0 dc {f(-6, 12)} ac 1", f"rs s {r.choice(N)} {r.choice([200, 500, 1000, 2000])}"]
    if r.random() < .6: L += [f"v2 u 0 dc {f(-3, 8)}", f"ru u {r.choice(N)} {r.choice([500, 1000, 3000])}"]
    for i in range(n): L += [f"rg{i} {N[i]} 0 {r.choice([1000, 3000, 10000, 100000])}", f"cg{i} {N[i]} 0 {r.choice(['1n', '3n', '10n'])}"]
    for i in range(n - 1): L.append(f"rn{i} {N[i]} {N[i + 1]} {r.choice([300, 1000, 5000])}")
    vt, vh, it, ih = f(-.5, 2), f(.05, 1.5), f(-1, 2), f(.05, 1.5)
    L += [f".model sm sw(vt={vt} vh={vh} ron={r.choice([10, 50, 200])} roff=1e9)", f".model wm csw(it={it}m ih={ih}m ron={r.choice([10, 50, 200])} roff=1e9)"]
    for k in range(r.randint(1, 3)):
        a, b = r.sample(N + ["0", "0"], 2) if r.random() < .8 else (r.choice(N), "0")
        if a == b: b = [x for x in N if x != a][0]
        if r.random() < .7:
            c, d = r.choice([(a, b), (a, b), tuple(r.sample(N + ["0"], 2))])
            L.append(f"s{k} {a} {b} {c} {d} sm{r.choice(['', '', '', ' on', ' off'])}")
        elif r.random() < .5: L += [f"vm{k} {a} q{k} 0", f"w{k} q{k} {b} vm{k} wm{r.choice(['', ' on'])}", f"rm{k} q{k} 0 1meg"]
        else:
            c, d = r.sample(N + ["0"], 2)
            L += [f"vm{k} {c} q{k} 0", f"rm{k} q{k} {d} 1k", f"w{k} {a} {b} vm{k} wm"]
    if r.random() < .3:
        a, b = r.sample(N + ["0"], 2)
        L += [f"d1 {a} {b} dm", ".model dm d is=1e-14 cjo=1n"]
    extra = "" if r.random() < .6 else ".nodeset " + " ".join(f"v({q})={f(-3, 8)}" for q in N) + "\n"
    return "\n".join(L) + "\n", N[-1], extra


def drawn(seed):
    cards, node, extra = draw(seed)
    verdict, words, closed, inside = judge(cards, node, extra)
    before = ""
    if BEFORE:
        status, _, plots = run(deck(cards, extra + ".op"), BEFORE)
        ours = run(deck(cards, extra + ".op"))[2]
        before = "main stops" if status != 0 or not plots else "as on main" if ours and not apart(ours[0][1], plots[0][1], 1e-6, 1e-9) else "main has another"
    return seed, verdict, before, words, inside


if __name__ == "__main__":
    if not OURS: sys.exit(__doc__)
    first, last = (int(a) for a in (sys.argv[1:] + ["0", "250"][len(sys.argv) - 1:])[:2])
    with ThreadPoolExecutor(8) as pool: rows = list(pool.map(drawn, range(first, last)))
    for (verdict, before), n in sorted(collections.Counter(r[1:3] for r in rows).items()): print(f"{n:5}  {verdict:9} {before}")
    print(f"{sum(r[1] == 'right' and r[4] for r in rows):5}  of the right ones have a switch closed inside its band")
    bad = [r for r in rows if r[1] in ("false", "analysis")]
    for r in bad[:20]: print(f"seed {r[0]}: {r[1]}: {r[3][:300]}")
    sys.exit(bool(bad))
