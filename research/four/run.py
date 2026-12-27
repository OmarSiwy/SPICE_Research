"""Each program once over the netlists of write.py: does it end, and is its answer the suite's.
SPRACK=<the fork, built> SPRACK_SUITE=<the suite> SPRACK_CIRCUIT_SPICE=<our program>, with ngspice, Xyce and vacask on the PATH; JOBS=8 at once.
    run.py <folder> <results.tsv> [part of a deck's path ...]

The oracle is the value stored with the deck, ngspice's or a formula's, to the deck's own tolerance (atol + rtol * |value|), read at the stored points of the axis by a straight line
between the program's own. The score is the worst value in units of that tolerance: `right` to 1, `close` to 10, else `off`. In a transient each program has steps
of its own, so there the tolerance is of the wave's highest value, and a value may stand within a hundredth of the run beside its time (`near` of SPRack's tests/suite.py): the stored
tolerance was made for the same program at the same steps. Measurements, poles, Fourier tables and an oscillator's frequency are read as well. Where nothing stored can be compared, ngspice's
run of the same circuit is the oracle, to 0.1%. A deck that needs XSPICE (`poly`, `rshunt`) or a compiled model
runs in the ngspice NGSPICE_X names, for the 47 here is built without either; PSP103_OSDI names that model. The scores say nothing of time."""
import bisect, collections, importlib.util, json, os, re, subprocess, sys, tempfile, time
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, os.environ["SPRACK"] + "/tests")
import suite
from write import SUITE, TO

spec = importlib.util.spec_from_file_location("rawcheck", os.environ["SPRACK_SUITE"] + "/tools/rawcheck.py")
suite.rawcheck = importlib.util.module_from_spec(spec); spec.loader.exec_module(suite.rawcheck)
PLOTS = {"harmonic balance analysis": "harmonic balance", "periodic steady state trap": "periodic steady state", "pss periodic noise analysis": "periodic noise analysis",  # VACASK's names
         "pac small signal analysis": "periodic ac analysis", "ac stability analysis": "loop stability analysis"}
COLUMNS = {"pnoise_density": "v(onoise_spectrum)", "hbnoise_density": "v(onoise_spectrum)", "loop_gain": "v(w)", "loop_gain_forward": "v(wf)", "loop_gain_reverse": "v(wr)"}
LAST, simulate, voltage = {}, suite.simulate, suite.compared
def kept(sim, path, text, _, work):
    """suite.py's run, its exit code and what it says kept, with stderr: circuit-spice refuses there. Its limit is ours: Xyce took 408 s for a right answer on a full machine."""
    LAST["code"], LAST["said"], raw = simulate(sim, path, text, 1500, work)
    return LAST["code"], LAST["said"], raw
def both(args, **o):
    done = subprocess_run(args, **o); done.stdout = (done.stdout or b"") + (done.stderr or b"") if o.get("capture_output") else done.stdout
    return done
suite.simulate, subprocess_run, suite.subprocess = kept, subprocess.run, type("Both", (), {"run": staticmethod(both), "DEVNULL": subprocess.DEVNULL, "TimeoutExpired": subprocess.TimeoutExpired})
suite.compared = lambda column: column != "v(v-sweep)" and not re.search(r"_int\d+\)$|#(?!branch$)", column)  # the currents too: the suite stores them
fold, transfer, command = suite.fold, suite.transfer, suite.command


def named(name):
    """A plot's name, its steps' values as numbers in one order: `operating point (rv=1000)`."""
    base, _, steps = name.lower().partition(" (")
    pairs = sorted(re.findall(r"([^\s=,]+)=([^\s,)]+)", steps))
    def number(v):
        try: return f"{float(v):g}"
        except ValueError: return v
    return base + (" (" + ", ".join(f"{k}={number(v)}" for k, v in pairs) + ")" if pairs else "")


def folded(plots):
    """suite.py's, one plot at a time: Xyce's steps in the plot's name, and a DC sweep of a parameter, whose axis has its name."""
    out = []
    for name, cols, *rest in plots:
        step = re.match(r"(?i)step analysis: step \d+ of \d+ params:((?:\s+name = \S+ value = \S+)+)\s+(.*)", name)
        if step: name = step[2]
        if name.lower() == "dc transfer characteristic" and rest[0] > 1 and "(" not in cols[0]: cols = ["sweep", *cols[1:]]
        for n, *more in fold([(name, cols, *rest)]):
            out.append((named(n + " (" + ", ".join("=".join(p) for p in re.findall(r"name = (\S+) value = (\S+)", step[1])) + ")") if step else n, *more))
    return out
def one_source(name, cols):
    """A `.tf` of one source has it in its name, for a deck may have two."""
    name, cols = transfer(name, cols)
    sources = [c[5:-1] for c in cols if c.startswith("v(tf.")]
    return (name + " of " + sources[0] if len(sources) == 1 and sources[0] else name), cols
def with_xspice(sim, deck, raw):
    args = command(sim, deck, raw)
    return [os.environ["NGSPICE_X"], *args[1:]] if sim == "ngspice" and os.environ.get("NGSPICE_X") and re.search(r"(?im)^(?!\*).*(\bpoly\s*\(|\brshunt\b|\bpre_osdi\b|\bpsp103va\b)", open(LAST["deck"], encoding="utf-8").read()) else args
suite.fold, suite.transfer, suite.command = folded, one_source, with_xspice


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


def fourier(to, path, text, work):
    """The tables of `.four`, which ngspice prints and Xyce writes to a file: {plot: (axis, {magnitude}, rows)}."""
    said = LAST["said"]
    if to == "xyce" and re.search(r"(?im)^\.four\b", text):
        with tempfile.TemporaryDirectory(dir=work) as d:
            with open(d + "/deck.x.cir", "w", encoding="utf-8") as f: f.write(text)
            subprocess_run(["Xyce", "deck.x.cir"], cwd=d, capture_output=True, timeout=300, stdin=subprocess.DEVNULL)
            said = open(d + "/deck.x.cir.four0", encoding="utf-8").read() if os.path.exists(d + "/deck.x.cir.four0") else ""
    out = {}
    for of, table in re.findall(r"Fourier analysis for (\S+):(.*?)(?=Fourier analysis for|\Z)", said, re.S):
        rows = [[complex(float(x)) for x in l.split()] for l in table.splitlines() if re.fullmatch(r"\s*\d+(\s+[-+.\de]+){5}\s*", l)]
        if rows: out[f"fourier analysis {of.lower()}"] = out["fourier analysis"] = ("harmonic", {"magnitude": 2}, rows)
    return out


def printed(path, text, work):
    """What ngspice says of a deck run without a raw file: beside one it takes no measurement and no Fourier table."""
    with tempfile.TemporaryDirectory(dir=work) as d:
        for e in os.listdir(os.path.dirname(path)): os.symlink(os.path.join(os.path.dirname(path), e), os.path.join(d, e))
        with open(d + "/deck.x.cir", "w", encoding="utf-8") as f: f.write(text)
        args = [a for a in suite.command("ngspice", "deck.x.cir", "-r") if a != "-r"]
        return both(args, cwd=d, capture_output=True, timeout=300, stdin=subprocess.DEVNULL).stdout.decode(errors="replace")


def fewer(text, want):
    """A netlist of VACASK that saves the stored columns alone: of 4,000 inverters it writes 2 GB otherwise."""
    names = [m for p in want for c in p["columns"] if (m := re.fullmatch(r"([vi])\((.+)\)", c))]
    where = {"i": r"(?im)^(%s) \(", "v": r"(?im)^\S+ \((?:[^()\n]* )?(%s)(?: [^()\n]*)?\)"}  # its names have a case: a source Vdd may stand on a node vdd
    spelt = [f"{m[1]}({s[1]})" for m in names if (s := re.search(where[m[1]] % re.escape(m[2]), text))]
    return re.sub(r"(?m)^control$", "control\nsave " + " ".join(dict.fromkeys(spelt)), text, count=1)


def shown(v): return f"{v:.6g}" if isinstance(v, float) or v.imag else f"{v.real:.6g}"


def near_one(xs, x):
    i = bisect.bisect_left(xs, x)
    return any(abs(y - x) <= 1e-6 * abs(x) for y in xs[max(i - 1, 0):i + 1])


def measured(checks, said):
    """(worst score, where, measurements compared): what a program prints as `name = value`."""
    worst, where, seen = 0.0, "", 0
    for c in checks:
        m = re.search(rf"(?im)^\s*{re.escape(c['name'])}\s*=\s*(\S+)", said)
        if not m: continue
        seen += 1
        try: got = float(m[1])
        except ValueError: return float("inf"), f"{c['name']}: {c['value']}, here {m[1]}", seen
        mantissa, _, power = m[1].lower().partition("e")
        score = abs(got - c["value"]) / (c["atol"] + c["rtol"] * abs(c["value"]) + 0.5 * 10.0 ** (int(power or 0) - len(mantissa.partition(".")[2])))
        if not score <= worst: worst, where = score, f"{c['name']}: {c['value']:.6g}, here {got:.6g}"
    return worst, where, seen


def stored(want, found, text):
    """(worst score, where, columns compared) of a run against the stored plots."""
    worst, where, seen = 0.0, "", 0
    source = iter(re.findall(r"(?im)^\.tf\s+(?:v\([^)]*\)|\S+)\s+(\S+)", text))
    for plot in want:
        name, axis = named(plot["name"]), plot.get("axis") or {}
        have = found.get(name) or (found.get("operating point") if name.startswith("dc ") and len(axis.get("values") or [0]) == 1 else None)
        if name == "transfer function":
            of = next(source, "").lower()
            have = next((h for n, h in found.items() if n.startswith("transfer function") and f"v(tf.{of})" in h[1]), None)
            if have: have = have[0], {c: i for c, i in have[1].items() if not re.match(r"v\((tf|zin)\.", c) or c.endswith(f".{of})")}, have[2]
        if not have and plot["match"] == "unordered" and not any(w["values"] for w in plot["columns"].values()): seen += 1; continue  # no poles, and none told
        if have and not plot["columns"]:  # an oscillator: its frequency
            for row, x in zip(plot.get("row_indices") or [], axis["values"]):
                got, seen = have[2][row][0].real, seen + 1; score = abs(got - x) / (axis["atol"] + axis["rtol"] * abs(x))
                if not score <= worst: worst, where = score, f"frequency: {x:.6g}, here {got:.6g}"
            continue
        if have and plot["match"] == "unordered":  # poles and zeros: each wanted one has its own
            for kind in ("pole", "zero"):
                wanted, had = [[z for c, z in l if kind in c.lower()] for l in ([(c, complex(*v) if isinstance(v, list) else complex(v)) for c, w in plot["columns"].items() for v in w["values"]],
                                                                               [(c, have[2][0][i]) for c, i in have[1].items()])]
                if kind not in " ".join(plot["columns"]).lower(): continue  # `pol`: the zeros are not asked for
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
            side = re.fullmatch(r"tf_h(-?\d+)", column)  # a sideband of the output, whose node is `out` in every deck of the suite
            at_column = next((c for c in ((f"v(out)_h{side[1]}", f"v(out;{side[1]})") if side else (plain(column),)) if c in cols), None)
            if at_column is None: continue
            i, values = cols[at_column], [complex(*v) if isinstance(v, list) else complex(v) for v in w["values"] if v is not None]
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
    expect, deck = json.load(open(SUITE + name + ".expected.json")).get("expect") or {}, open(SUITE + name + ".sp", encoding="utf-8", errors="replace").read()
    want, checks = list(expect.get("plots") or []), expect.get("checks") or []
    want += [{"name": c["plot"], "match": "unordered", "columns": {k: {"values": c[k + "s"], "rtol": c["rtol"], "atol": c["atol"]} for k in ("pole", "zero") if k == "pole" or not re.search(r"(?im)^\.pz\b.*\bpol\s*$", deck)}} for c in checks if c["kind"] == "pole_zero_sets"]
    random, out, oracle = suite.RANDOM.search(re.sub(r"(?m)^\*.*$", "", deck.partition("\n")[2])), {}, None
    for to in sorted(TO, key=lambda t: t != "ngspice"):  # ngspice first: it is the oracle where none is stored
        if not row[to].startswith("yes"): out[to] = ("no", ""); continue
        path = folder + name + TO[to]
        LAST.update(code=None, said="", deck=path)
        text = open(path, encoding="utf-8").read()
        if to == "ngspice" and "psp103va" in text: text = text.replace("\n", f"\n.control\npre_osdi {os.environ['PSP103_OSDI']}\n.endc\n", 1)  # compiled, as the warning of SPRack asks
        if to == "vacask" and text.count("\n") > 5000: text = fewer(text, want)
        began = time.monotonic()
        try: found = spectrum(path, text, work) if to == "xyce" and re.search(r"(?im)^\.hb\b", text) else suite.plots(to, path, text, work)
        except Exception as e: found = f"{type(e).__name__}: {e}"
        if time.monotonic() - began > 2: print(f"{name} {to}: about {time.monotonic() - began:.0f} s with others beside it", file=sys.stderr, flush=True)  # what a clock would cost, no time
        if isinstance(found, str) or LAST["code"]:
            said = " | ".join([l for l in LAST["said"].splitlines() if re.search(r"rror\b(?! Test)|abort|NOT COMPLETE|refused|not supported|not found|not defined|not finite|Transient failure|Operating Point Failed|ingular|nknown (?!s =)", l)][:3]) or str(found)
            out[to] = ("timeout" if LAST["said"] == "timeout" else "stops", f"exit {LAST['code']}: {said}"[:300]); continue
        found = {named(PLOTS.get(k, k)): v for k, v in found.items()}
        if to == "ngspice": oracle = {k: (axis, {c: i for c, i in cols.items() if voltage(c)}, rows) for k, (axis, cols, rows) in found.items()}
        if to == "ngspice" and re.search(r"(?im)^\.(four|meas)", text): LAST["said"] += printed(path, text, work)
        said = LAST["said"]
        if to != "espice": found.update(fourier(to, path, text, work))
        score, where, seen = stored(want, found, deck)
        more = measured([c for c in checks if c["kind"] == "measure"], said)
        if more[0] > score: score, where = more[:2]
        seen += more[2]
        if seen and score > 1 and random: out[to] = ("random", where); continue
        if seen: out[to] = ("right" if score <= 1 else "close" if score <= 10 else "off", f"{score:.3g} {where}" if score > 1 else ""); continue
        if to == "ngspice" or not oracle or not any(n for _, n, _ in oracle.values()): out[to] = ("the oracle itself" if to == "ngspice" else "nothing to compare", ", ".join(found)[:200]); continue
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
