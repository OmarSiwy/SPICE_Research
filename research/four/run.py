"""Each program once over the netlists of write.py: does it end, and is its answer the suite's.
SPRACK=<the fork, built> SPRACK_SUITE=<the suite> SPRACK_CIRCUIT_SPICE=<our program>, with ngspice, Xyce and vacask on the PATH; JOBS=8 at once.
    run.py <folder> <results.tsv> [part of a deck's path ...]

The oracle is the value stored with the deck, ngspice's or a formula's, to the deck's own tolerance (atol + rtol * |value|), read at the stored points of the axis by a straight line
between the program's own. The score is the worst value in units of that tolerance: `right` to 1, `close` to 10, else `off`. In a transient each program has steps
of its own, so there the tolerance is of the wave's highest value, and a value may stand within a hundredth of the run beside its time (`near` of SPRack's tests/suite.py): the stored
tolerance was made for the same program at the same steps. Where nothing stored can be compared, ngspice's run of the same circuit is the oracle, to 0.1%. The scores say nothing of time."""
import collections, glob, importlib.util, json, os, re, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, os.environ["SPRACK"] + "/tests")
import suite
from write import SUITE, TO

spec = importlib.util.spec_from_file_location("rawcheck", os.environ["SPRACK_SUITE"] + "/tools/rawcheck.py")
suite.rawcheck = importlib.util.module_from_spec(spec); spec.loader.exec_module(suite.rawcheck)
LAST, simulate, voltage = {}, suite.simulate, suite.compared
def kept(*a):
    LAST["code"], LAST["said"], raw = simulate(*a)
    return LAST["code"], LAST["said"], raw
suite.simulate = kept
suite.compared = lambda column: column != "v(v-sweep)" and not suite.INNER.search(column)  # the currents too: the suite stores them


def plain(name):
    """A column's name, one for the four: v1#branch is i(v1)."""
    name = name.lower().replace(":", ".")
    return re.sub(r"^(.+)#branch$", r"i(\1)", name)


def shown(v): return f"{v:.6g}" if isinstance(v, float) or v.imag else f"{v.real:.6g}"


def stored(want, found):
    """(worst score, where, columns compared) of a run against the stored plots."""
    worst, where, seen = 0.0, "", 0
    for plot in want:
        name, axis = plot["name"].lower(), plot.get("axis") or {}
        have = found.get(name) or (found.get("operating point") if name.startswith("dc ") and len(axis.get("values") or [0]) == 1 else None)
        if not have or plot["match"] == "unordered": continue
        cols, rows = {plain(c): i for c, i in have[1].items()}, have[2]
        at, xs = axis.get("values"), [r[0].real for r in rows]
        rising = all(a <= b for a, b in zip(xs, xs[1:])) and not (name.startswith("dc ") and len(rows) == (plot.get("row_count") or len(at or [])))  # the same sweep: point by point
        for column, w in plot["columns"].items():
            if plain(column) not in cols: continue
            i, values = cols[plain(column)], [complex(*v) if isinstance(v, list) else complex(v) for v in w["values"] if v is not None]
            if len(values) != len(w["values"]) or not at and name != "operating point" and len(rows) != len(values): continue
            seen += 1
            wave = [[complex(t), v] for t, v in zip(at, values)] if axis.get("name") == "time" else []
            peak = max(map(abs, values), default=0) if wave else 0
            for k, v in enumerate(values):
                try:
                    if at and rising and len(rows) > 1: got = suite.sample(rows, xs, i, at[k])
                    else: got = rows[(plot.get("row_indices") or range(len(rows)))[k]][i]
                except (ValueError, IndexError): return float("inf"), f"{name}: does not reach {at[k] if at else k}", seen
                a, b = (abs(got), abs(v)) if w.get("magnitude") else (got, v)
                tolerance, far = w["atol"] + w["rtol"] * max(peak, abs(b)), abs(a - b)
                if wave and far > tolerance: far = suite.near(wave, 1, rows, i, at[k])
                score = far / tolerance
                if not score <= worst: worst, where = score, f"{column}{f' at {at[k]:.4g}' if at else ''}: {shown(b)}, here {shown(a)}"
    return worst, where, seen


def one(job):
    name, folder, work, row = job
    want = (json.load(open(SUITE + name + ".expected.json")).get("expect") or {}).get("plots") or []
    out, oracle = {}, None
    for to in sorted(TO, key=lambda t: t != "ngspice"):  # ngspice first: it is the oracle where none is stored
        if not row[to].startswith("yes"): out[to] = ("no", ""); continue
        path = folder + name + TO[to]
        LAST.update(code=None, said="")
        try: found = suite.plots(to, path, open(path, encoding="utf-8").read(), work)
        except Exception as e: found = f"{type(e).__name__}: {e}"
        if isinstance(found, str) or LAST["code"] != 0:
            said = found if isinstance(found, str) else next((l for l in LAST["said"].splitlines() if re.search("rror|abort|NOT COMPLETE", l)), "")
            out[to] = ("timeout" if LAST["said"] == "timeout" else "stops", f"exit {LAST['code']}: {said}"[:300]); continue
        if to == "ngspice": oracle = {k: (axis, {c: i for c, i in cols.items() if voltage(c)}, rows) for k, (axis, cols, rows) in found.items()}
        score, where, seen = stored(want, found)
        if seen: out[to] = ("right" if score <= 1 else "close" if score <= 10 else "off", f"{score:.3g} {where}" if score > 1 else ""); continue
        if to == "ngspice" or not oracle or not any(n for _, n, _ in oracle.values()): out[to] = ("nothing to compare", ", ".join(found)[:200]); continue
        bad = suite.judge(oracle, found, 1e-3, "ngspice")
        out[to] = ("right by ngspice", "") if not bad else ("off ngspice", bad[0][:300])
    return name, out


if __name__ == "__main__":
    folder, results, parts = os.path.abspath(sys.argv[1]) + "/", sys.argv[2], sys.argv[3:]
    lines = [l.rstrip("\n").split("\t") for l in open(folder + "table.tsv", encoding="utf-8")]
    rows = [dict(zip(lines[0], l)) for l in lines[1:]]
    rows = [r for r in rows if not parts or any(p in r["deck"] for p in parts)]
    tally = collections.Counter()
    with tempfile.TemporaryDirectory(prefix="four-", dir="/dev/shm") as work, ProcessPoolExecutor(int(os.environ.get("JOBS", 8))) as pool, open(results, "w", encoding="utf-8") as f:
        for kind in os.listdir(folder):  # a deck may name a file of its neighbour's folder
            if os.path.isdir(folder + kind): os.symlink(folder + kind, work + "/" + kind)
        f.write("deck\tanalysis\tprogram\tverdict\twhy\tSPRack warned\n")
        for r, (name, out) in zip(rows, pool.map(one, [(r["deck"], folder, work, r) for r in rows])):
            for to in TO:
                verdict, why = out[to]; tally[to, verdict] += 1
                f.write("\t".join([name, r["analysis"], to, verdict, " ".join(why.split()), "yes" if r[to] != "yes" and r[to].startswith("yes") else ""]) + "\n"); f.flush()
    verdicts = sorted({v for _, v in tally})
    print(f"{'':22}" + "".join(f"{t:>9}" for t in TO))
    for v in verdicts: print(f"{v:22}" + "".join(f"{tally[t, v]:>9}" for t in TO))
