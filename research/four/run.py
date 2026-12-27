"""Each program once over the netlists of write.py: does it end, and is its answer the suite's.
SPRACK=<the fork, built> SPRACK_SUITE=<the suite> SPRACK_CIRCUIT_SPICE=<our program>, with ngspice, Xyce and vacask on the PATH; JOBS=8 at once.
    run.py <folder> <results.tsv> [part of a deck's path ...]      run.py <results.tsv>: its tables again

The oracle is the value stored with the deck, ngspice's or a formula's, to the deck's own tolerance (atol + rtol * |value|), read at the stored points of the axis by a straight line
between the program's own. The score is the worst value in units of that tolerance: `right` to 1, `close` to 10, else `off`. In a transient each program has steps
of its own, so there the tolerance is of the wave's highest value, and a value may stand within a hundredth of the run beside its time (`near` of SPRack's tests/suite.py): the stored
tolerance was made for the same program at the same steps. Where nothing stored can be compared, ngspice's run of the same circuit is the oracle, to 0.1%. The scores say nothing of time."""
import bisect, collections, glob, importlib.util, json, os, re, subprocess, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, os.environ["SPRACK"] + "/tests")
import suite
from write import SUITE, TO

spec = importlib.util.spec_from_file_location("rawcheck", os.environ["SPRACK_SUITE"] + "/tools/rawcheck.py")
suite.rawcheck = importlib.util.module_from_spec(spec); spec.loader.exec_module(suite.rawcheck)
PLOTS = {"harmonic balance analysis": "harmonic balance", "periodic steady state trap": "periodic steady state", "pss periodic noise analysis": "periodic noise analysis"}  # VACASK's names
COLUMNS = {"pnoise_density": "v(onoise_spectrum)", "hbnoise_density": "v(onoise_spectrum)"}
LAST, simulate, voltage = {}, suite.simulate, suite.compared
def kept(*a):
    """suite.py's run, its exit code and what it says kept, with stderr: circuit-spice refuses there."""
    LAST["code"], LAST["said"], raw = simulate(*a)
    return LAST["code"], LAST["said"], raw
def both(args, **o):
    done = subprocess_run(args, **o); done.stdout = (done.stdout or b"") + (done.stderr or b"") if o.get("capture_output") else done.stdout
    return done
suite.simulate, subprocess_run, suite.subprocess = kept, subprocess.run, type("Both", (), {"run": staticmethod(both), "DEVNULL": subprocess.DEVNULL, "TimeoutExpired": subprocess.TimeoutExpired})
suite.compared = lambda column: column != "v(v-sweep)" and not suite.INNER.search(column)  # the currents too: the suite stores them


def plain(name):
    """A column's name, one for the four: v1#branch is i(v1)."""
    name = re.sub(r"^(.+)#branch$", r"i(\1)", name.lower().replace(":", "."))
    if name in COLUMNS or "output_impedance" in name: return COLUMNS.get(name, "v(output_resistance)")
    name = re.sub(r"^v\((tf|zin)\..*\)$", lambda m: {"tf": "v(transfer_function)", "zin": "v(input_resistance)"}[m[1]], name)
    return name if "(" in name else f"v({name})"


def spectrum(path, text, work):
    """Xyce's harmonic balance, which it writes to no raw file: printed, and its two-sided numbers as the amplitudes of the others."""
    end = text.lower().rindex("\n.end") + 1
    with tempfile.TemporaryDirectory(dir=work) as d:
        for e in os.listdir(os.path.dirname(path)): os.symlink(os.path.join(os.path.dirname(path), e), os.path.join(d, e))
        with open(d + "/deck.x.cir", "w", encoding="utf-8") as f: f.write(text[:end] + ".print hb file=hb.txt v(*)\n" + text[end:])
        done = both(["Xyce", "deck.x.cir"], cwd=d, capture_output=True, timeout=300, stdin=subprocess.DEVNULL)
        LAST.update(code=done.returncode, said=done.stdout.decode(errors="replace"))
        if not os.path.exists(d + "/hb.txt.HB.FD.prn"): return "does not run: " + LAST["said"][-300:]
        lines = open(d + "/hb.txt.HB.FD.prn", encoding="utf-8").read().splitlines()
    names = re.findall(r"Re\((\S+)\)(?=\s|$)", lines[0])
    rows = [[float(x) for x in l.split()] for l in lines[1:] if re.match(r"\s*\d+\s", l)]
    tab = [[complex(r[1])] + [abs(complex(*r[k:k + 2])) * (2 if r[1] > 0 else 1) + 0j for k in range(2, len(r), 2)] for r in rows if r[1] >= 0]
    return {"harmonic balance": ("frequency", {n.lower(): i + 1 for i, n in enumerate(names)}, tab)}


def shown(v): return f"{v:.6g}" if isinstance(v, float) or v.imag else f"{v.real:.6g}"


def near_one(xs, x):
    i = bisect.bisect_left(xs, x)
    return any(abs(y - x) <= 1e-6 * abs(x) for y in xs[max(i - 1, 0):i + 1])


def stored(want, found):
    """(worst score, where, columns compared) of a run against the stored plots."""
    worst, where, seen = 0.0, "", 0
    for plot in want:
        name, axis = plot["name"].lower(), plot.get("axis") or {}
        have = found.get(name) or (found.get("operating point") if name.startswith("dc ") and len(axis.get("values") or [0]) == 1 else None)
        if have and plot["match"] == "unordered":  # poles and zeros: each wanted one has its own
            for kind in ("pole", "zero"):
                wanted, had = [[z for c, z in l if kind in c.lower()] for l in ([(c, complex(*v) if isinstance(v, list) else complex(v)) for c, w in plot["columns"].items() for v in w["values"]],
                                                                               [(c, have[2][0][i]) for c, i in have[1].items()])]
                if len(wanted) != len(had): return float("inf"), f"{len(wanted)} {kind}s, here {len(had)}", seen + 1
                w = next((w for c, w in plot["columns"].items() if kind in c.lower()), None)
                for z in wanted:
                    seen, y = seen + 1, min(had, key=lambda y: abs(y - z)); had.remove(y); score = abs(y - z) / (w["atol"] + w["rtol"] * abs(z))
                    if not score <= worst: worst, where = score, f"{kind}: {shown(z)}, here {shown(y)}"
            continue
        if not have or name == "integrated noise": continue  # a total is each program's own rule between the points
        cols, rows = {plain(have[0]): 0, **{plain(c): i for c, i in have[1].items()}}, have[2]
        at, xs = axis.get("values"), [r[0].real for r in rows]
        rising = all(a <= b for a, b in zip(xs, xs[1:])) and not (name.startswith("dc ") and len(rows) == (plot.get("row_count") or len(at or [])))  # the same sweep: point by point
        for column, w in plot["columns"].items():
            if plain(column) not in cols: continue
            i, values = cols[plain(column)], [complex(*v) if isinstance(v, list) else complex(v) for v in w["values"] if v is not None]
            if len(values) != len(w["values"]) or not (at or plot.get("row_indices")) and name != "operating point" and len(rows) != len(values): continue
            size = w.get("magnitude") or name.startswith("harmonic balance")  # the suite stores the amplitude
            spread, met = (xs[-1] - xs[0]) / 100, 0
            wave = [[complex(t), v] for t, v in zip(at, values)] if axis.get("name") == "time" else []
            peak = max(map(abs, values), default=0) if wave else 0
            for k, v in enumerate(values):
                if at and rising and axis.get("name") == "time" and at[k] < xs[0] <= at[k] + spread: continue  # ngspice has no row at 0 under UIC
                if at and rising and axis.get("name") == "frequency" and not near_one(xs, at[k]): continue     # a grid of its own
                met += 1
                try:
                    if at and rising and len(rows) > 1: got = suite.sample(rows, xs, i, at[k])
                    else: got = rows[(plot.get("row_indices") or range(len(rows)))[k]][i]
                except (ValueError, IndexError): return float("inf"), f"{name}: does not reach {at[k] if at else k}", seen
                if column.endswith("noise_density"): got = got * got  # stored in V^2/Hz
                a, b = (abs(got), abs(v)) if size else (got, v)
                tolerance, far = w["atol"] + w["rtol"] * max(peak, abs(b)), abs(a - b)
                if wave and far > tolerance: far = suite.near(wave, 1, rows, i, at[k])
                score = far / tolerance
                if not score <= worst: worst, where = score, f"{column}{f' at {at[k]:.4g}' if at else ''}: {shown(b)}, here {shown(a)}"
            seen += met > 0
    return worst, where, seen


def one(job):
    name, folder, work, row = job
    want = (json.load(open(SUITE + name + ".expected.json")).get("expect") or {}).get("plots") or []
    out, oracle = {}, None
    for to in sorted(TO, key=lambda t: t != "ngspice"):  # ngspice first: it is the oracle where none is stored
        if not row[to].startswith("yes"): out[to] = ("no", ""); continue
        path = folder + name + TO[to]
        LAST.update(code=None, said="")
        text = open(path, encoding="utf-8").read()
        try: found = spectrum(path, text, work) if to == "xyce" and re.search(r"(?im)^\.hb\b", text) else suite.plots(to, path, text, work)
        except Exception as e: found = f"{type(e).__name__}: {e}"
        if isinstance(found, str) or LAST["code"]:
            said = " | ".join([l for l in LAST["said"].splitlines() if re.search(r"rror\b|abort|NOT COMPLETE|refused|not supported|nknown (?!s =)", l)][:3]) or str(found)
            out[to] = ("timeout" if LAST["said"] == "timeout" else "stops", f"exit {LAST['code']}: {said}"[:300]); continue
        found = {PLOTS.get(k, k): v for k, v in found.items()}
        if to == "ngspice": oracle = {k: (axis, {c: i for c, i in cols.items() if voltage(c)}, rows) for k, (axis, cols, rows) in found.items()}
        score, where, seen = stored(want, found)
        if seen and score > 1 and suite.RANDOM.search(text): out[to] = ("random", where); continue
        if seen: out[to] = ("right" if score <= 1 else "close" if score <= 10 else "off", f"{score:.3g} {where}" if score > 1 else ""); continue
        if to == "ngspice" or not oracle or not any(n for _, n, _ in oracle.values()): out[to] = ("the oracle itself" if to == "ngspice" else "nothing to compare", ", ".join(found)[:200]); continue
        bad = suite.judge(oracle, found, 1e-3, "ngspice")
        out[to] = ("right by ngspice", "") if not bad else ("off ngspice", bad[0][:300])
    return name, out


def tables(results):
    """The verdicts, and by kind of deck how many of those written are right."""
    rows = [l.rstrip("\n").split("\t") for l in open(results, encoding="utf-8")][1:]
    tally, kinds = collections.Counter((r[2], r[3]) for r in rows), collections.defaultdict(collections.Counter)
    print(f"{'':22}" + "".join(f"{t:>10}" for t in TO))
    for v in sorted({v for _, v in tally}): print(f"{v:22}" + "".join(f"{tally[t, v]:>10}" for t in TO))
    right = collections.defaultdict(set)
    for name, _, to, verdict, *_ in rows:
        kinds[name.split("/")[0]][to, "right"] += verdict.startswith("right"); kinds[name.split("/")[0]][to, "written"] += verdict != "no"; kinds[name.split("/")[0]]["decks"] += to == "ngspice"
        if verdict.startswith("right"): right[name].add(to)
    print(f"\n{'right of written':16}{'decks':>6}" + "".join(f"{t:>10}" for t in TO))
    for k in sorted(kinds): print(f"{k:16}{kinds[k]['decks']:>6}" + "".join(f"{kinds[k][t, 'right']:>5} /{kinds[k][t, 'written']:>3}" for t in TO))
    print("right in all four", sum(len(s) == 4 for s in right.values()), "; in ours, ngspice and Xyce", sum({"espice", "ngspice", "xyce"} <= s for s in right.values()), "; in ours, ngspice and VACASK", sum({"espice", "ngspice", "vacask"} <= s for s in right.values()))


if __name__ == "__main__":
    if len(sys.argv) == 2: sys.exit(tables(sys.argv[1]))  # of a run that was made
    folder, results, parts = os.path.abspath(sys.argv[1]) + "/", sys.argv[2], sys.argv[3:]
    lines = [l.rstrip("\n").split("\t") for l in open(folder + "table.tsv", encoding="utf-8")]
    rows = [dict(zip(lines[0], l)) for l in lines[1:]]
    rows = [r for r in rows if not parts or any(p in r["deck"] for p in parts)]
    with tempfile.TemporaryDirectory(prefix="four-", dir="/dev/shm") as work, ProcessPoolExecutor(int(os.environ.get("JOBS", 8))) as pool, open(results, "w", encoding="utf-8") as f:
        for kind in os.listdir(folder):  # a deck may name a file of its neighbour's folder
            if os.path.isdir(folder + kind): os.symlink(folder + kind, work + "/" + kind)
        f.write("deck\tanalysis\tprogram\tverdict\twhy\tSPRack warned\n")
        for r, (name, out) in zip(rows, pool.map(one, [(r["deck"], folder, work, r) for r in rows])):
            for to in TO:
                verdict, why = out[to]
                f.write("\t".join([name, r["analysis"], to, verdict, " ".join(why.split()), "yes" if r[to] != "yes" and r[to].startswith("yes") else ""]) + "\n"); f.flush()
    tables(results)
