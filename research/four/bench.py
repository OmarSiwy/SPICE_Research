"""The four programs against the clock on one circuit of the suite, whose size is a number: in turns on one core, then as each does by itself, the error beside the time.
    bench.py <circuit> <size> [reltol=1e-3 | equal=<rms error>] [turns=3] [trial | ready]     bench.py list     bench.py check
SPRACK=<the fork, built> SPRACK_CIRCUIT_SPICE=<our program> NGSPICE=<serial> NGSPICE_OMP=<OpenMP>, Xyce and vacask on the PATH; SPRACK_SUITE=<the suite> for `check`.
FOUR_BENCH: the folder of netlists and careful answers (default: `four-bench` beside the work folder).

One command does it all: the SPRack circuit and its four netlists; the careful run of each program, once, through busy.sh; then each turn as a run of its own under timed.sh, again where it says
DISTURBED. `trial` runs one turn through busy.sh in its place: it shows that everything ends, and its times are not to be believed. `ready` stops before the clock. A clocked line goes to bench.tsv beside this file.
`equal=1e-2` takes for each program the loosest reltol of LADDER whose rms error is under that, found without a clock: reltol does not mean the same in the four.

The same for all: the circuit, ngspice's bound on a step, reltol, abstol 1e-12, vntol 1e-6 (Xyce has none), the few nodes written, the core. ngspice runs with both its solvers.
Seconds: the whole process, the reading of the netlist too; `start` is a circuit of one resistor.
Error: against the program's own careful run (FINE and a tenth of the step's bound, a quarter in the circuits of a million steps), at 100,001 instants, over the swing of each node (at least a hundredth of the
greatest): the worst node's rms, and the worst instant. A program that has no careful run is held to the next one's and says so. `apart`: how far its careful run is from ngspice's, the same rms: where
that is not far under the error, the models differ, and a time stands against its own answer only."""
import array, bisect, hashlib, json, os, re, resource, shutil, statistics, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = os.path.join(HERE, "..", "..", "..", "build")  # busy.sh and timed.sh
STORE = os.environ.get("FOUR_BENCH") or os.path.abspath(os.path.join(HERE, "..", "..", "..", "..", "..", "four-bench"))
FAST = {"reltol": "1e-3", "abstol": "1e-12", "vntol": "1e-6"}
FINE = {"reltol": "1e-6", "abstol": "1e-12", "vntol": "1e-9"}  # at abstol 1e-15 VACASK stops on `parallel`
FINE_OF = {"graetz": FAST}  # the step alone: at a tighter reltol ngspice and Xyce stop, "timestep too small"
LADDER = ("1e-3", "3e-4", "1e-4", "3e-5", "1e-5", "3e-6", "1e-6")
PROGRAMS = {"circuit-spice": "espice", "ngspice": "ngspice", "ngspice klu": "ngspice", "Xyce": "xyce", "VACASK": "vacask"}
GRID = 100_000
TURN_LIMIT = 120  # seconds a program has in a turn: five of them stay under timed.sh's ten minutes


def mos1(c):
    c.model("nch", "mos1", "n", vto=0.7, kp="110u", gamma=0.4, phi=0.65, **{"lambda": 0.04})
    c.model("pch", "mos1", "p", vto=-0.7, kp="50u", gamma=0.57, phi=0.65, **{"lambda": 0.05})
    c.V("dd", "vdd", 0, 1.8)


def inverter(c, k, gate, out):
    c.M(f"n{k}", out, gate, 0, 0, "nch", w="0.5u", l="0.18u")
    c.M(f"p{k}", out, gate, "vdd", "vdd", "pch", w="1u", l="0.18u")
    c.C(f"l{k}", out, 0, "10f")


def ladder(c, n):
    c.V("in", "in", 0, 0, pulse=(0, 1, 0, "1n", "1n", "50n", "100n"))
    for k in range(1, n + 1):
        c.R(k, f"n{k - 1}" if k > 1 else "in", f"n{k}", "1k")
        c.C(k, f"n{k}", 0, "1p")
    return "n1 n5 n20 n50"


def grid(c, n):
    c.V("dd", "n_0_0", 0, 5)
    c.V("gnd", f"n_{n - 1}_{n - 1}", 0, 0)
    k = 0
    for i in range(n):
        for j in range(n):
            for name, there, to in (("h", j + 1 < n, f"n_{i}_{j + 1}"), ("v", i + 1 < n, f"n_{i + 1}_{j}")):
                if there: k += 1; c.R(f"{name}{k}", f"n_{i}_{j}", to, "1k")
    return f"n_0_1 n_{n // 4}_{n // 3} n_{n // 2}_{n // 4} n_{n - 1}_{n - 2}"


def chain(c, n):
    mos1(c)
    c.V("in", "in", 0, pulse=(0, 1.8, 0, "0.1n", "0.1n", "5n", "10n"))
    for k in range(1, n + 1): inverter(c, k, f"s{k - 1}" if k > 1 else "in", f"s{k}")
    return "s1 s2 s20 s100 s200"


def parallel(c, n):
    mos1(c)
    c.V("in", "in", 0, pulse=(0, 1.8, 0, "0.1n", "0.1n", "5n", "10n"))
    for k in range(1, n + 1): inverter(c, k, "in", f"out{k}")
    return f"out1 out{n // 2} out{n}"


def opamps(c, n):
    """n = 10, 20 or 50 lengths by a number of widths, as in the suite's 200 and 5,000."""
    lengths = {200: 10, 1000: 20, 5000: 50}[n]
    widths = n // lengths
    mos1(c)
    c.V("bias", "vbias", 0, 1.0)
    c.V("inp", "inp", 0, 0.9, ac=1)
    c.V("inn", "inn", 0, 0.9)
    for i in range(1, n + 1):
        w, l = divmod(i - 1, lengths)
        size = {"w": f"{0.5 * 100 ** (w / (widths - 1)):.3f}u", "l": f"{0.1 * 50 ** (l / (lengths - 1)):.3f}u"}
        c.M(f"1_{i}", f"d1_{i}", "inp", f"tail_{i}", 0, "nch", **size)
        c.M(f"2_{i}", f"out_{i}", "inn", f"tail_{i}", 0, "nch", **size)
        c.M(f"3_{i}", f"d1_{i}", f"d1_{i}", "vdd", "vdd", "pch", w="2u", l="1u")
        c.M(f"4_{i}", f"out_{i}", f"d1_{i}", "vdd", "vdd", "pch", w="2u", l="1u")
        c.M(f"5_{i}", f"tail_{i}", "vbias", 0, 0, "nch", w="4u", l="1u")
        c.C(f"l_{i}", f"out_{i}", 0, "100f")
    return f"out_1 d1_1 out_{n // 2} out_{n}"


def rc(c, n):
    c.V("s", 1, 0, 0, pulse=(0, 1, "1u", "1u", "1u", "1m", "2m"))
    c.R(1, 1, 2, "1k")
    c.C(1, 2, 0, "1u")
    return "2"


def rectifier_diode(c):
    c.model("d1n4007", "diode", **{"is": "76.9p", "rs": "42.0m", "bv": "1.00k", "ibv": "5.00u", "cjo": "26.5p", "m": 0.333, "n": 1.45})


def graetz(c, n):
    rectifier_diode(c)
    c.V("s", "inp", "inn", 0, sin=(0, 20, 50))
    for k, (a, b) in enumerate((("inp", "outp"), ("outn", "inp"), ("inn", "outp"), ("outn", "inn")), 1): c.D(k, a, b, "d1n4007")
    c.C("l", "outp", "outn", "100u")
    c.R("l", "outp", "outn", "1k")
    c.R("gnd1", "inn", 0, "1meg")
    c.R("gnd2", "outn", 0, "1meg")
    return "inp outp outn"


def mul(c, n):
    rectifier_diode(c)
    c.V("s", "a", 0, 0, sin=(0, 50, "100k"))
    c.R(1, "a", 1, 0.01)
    for k, (a, b) in enumerate(((1, 2), (0, 10), (2, 3), (10, 20)), 1): c.C(k, a, b, "100n")
    for k, (a, b) in enumerate(((0, 2), (2, 10), (10, 3), (3, 20)), 1): c.D(k, a, b, "d1n4007")
    return "2 10 3 20"


# name: what builds it, the sizes (the suite's own marked in SUITE), what the number is, the analysis (step, stop) in seconds or None, the careful run's division of the step
CIRCUITS = {
    "ladder": (ladder, (1000, 10_000, 100_000), "sections of an RC ladder, .tran", lambda n: (1e-9, 200e-9), 10),
    "grid": (grid, (32, 100, 300), "nodes a side of a resistor mesh, .op", None, 1),
    "chain": (chain, (256, 1000, 4000), "inverters in a chain, MOS1, .tran", lambda n: (0.1e-9, 50e-9), 10),
    "parallel": (parallel, (100, 2000, 10_000), "inverters side by side, MOS1, .tran", lambda n: (0.1e-9, 50e-9), 10),
    "opamps": (opamps, (200, 1000, 5000), "amplifiers of many widths, MOS1, .ac", None, 1),
    "rc": (rc, (10_000, 1_000_000), "steps of an RC under a pulse train (VACASK's)", lambda n: (1e-6, n * 1e-6), 4),
    "graetz": (graetz, (20_000, 1_000_000), "steps of a rectifier, Gear (VACASK's)", lambda n: (1e-6, n * 1e-6), 4),
    "mul": (mul, (10_000, 500_000), "steps of a voltage multiplier, Gear (VACASK's)", lambda n: (1e-8, n * 1e-8), 4)}
SUITE = {("ladder", 1000): "scaling_rc_ladder_1k", ("ladder", 100_000): "scaling_rc_ladder_100k", ("grid", 32): "scaling_resistor_grid_32x32", ("grid", 100): "scaling_resistor_grid_100x100",
         ("chain", 256): "scaling_inverter_chain_256", ("chain", 4000): "scaling_inverter_chain_4k", ("parallel", 100): "scaling_parallel_inverters_100", ("parallel", 2000): "scaling_parallel_inverters_2000",
         ("opamps", 200): "sweep_opamp_wl_200", ("opamps", 5000): "sweep_opamp_wl_5000", ("rc", 1_000_000): "vacask_rc", ("graetz", 1_000_000): "vacask_graetz", ("mul", 500_000): "vacask_mul"}


def circuit(name, size, options, part=1):
    """The SPRack circuit with its analysis, and the nodes that are compared."""
    sys.path.insert(0, os.environ["SPRACK"] + "/tests")
    import _src, sprack
    build, _, what, span, _ = CIRCUITS[name]
    c = sprack.Circuit(f"{name} {size}: {what}", dialect="ngspice")
    watch = build(c, size)
    c.options(**options, **({"method": "gear"} if name in ("graetz", "mul") else {}))
    if span:
        step, stop = span(size)
        c.tran(f"{step / part:.12g}", f"{stop:.12g}", 0, f"{step / part:.12g}")
    elif name == "grid": c.op()
    else: c.ac("dec", 10, 1, "1G")
    return c, watch.split()


def netlist(c, watch, program):
    """SPRack's netlist, and in it which nodes are written: SPRack has no word of its own for that in all four."""
    to = PROGRAMS[program]
    text = str(c.netlist(to))  # strict: an error of SPRack's stops here
    nodes = " ".join(f"v({n})" for n in watch)
    if to == "vacask": return text.replace("\ncontrol\n", f"\ncontrol\nsave {nodes}\n", 1)
    kind = next(k for k in ("tran", "ac", "op") if re.search(rf"(?m)^\.{k}\b", text))
    line = f".save {nodes}\n" if to != "xyce" else "" if kind == "op" else f".print {kind} format=raw file=r.raw {nodes}\n"
    return re.sub(r"(?m)^\.end\b", line + (".options klu\n" if program == "ngspice klu" else "") + ".end", text)


def command(program, deck, alone):
    """One thread, or `alone` as the program does by itself."""
    if program == "circuit-spice": return [os.environ["SPRACK_CIRCUIT_SPICE"], deck, "out=r.raw", "format=raw"] + ([] if alone else ["threads=1"])
    if program.startswith("ngspice"): return [os.environ["NGSPICE_OMP" if alone else "NGSPICE"], "-n", "-b", "-r", "r.raw", deck]
    if program == "Xyce": return ["Xyce", *(["-r", "r.raw"] if re.search(r"(?m)^\.op\b", open(deck, encoding="utf-8").read()) else []), deck]
    return ["vacask", "-qp", "-sp", deck]


def run(program, deck, alone=False, limit=3000, core=None):
    """(seconds of the process, its result's file in a folder of its own that the caller removes); RuntimeError where it has no answer or passes the limit."""
    d = tempfile.mkdtemp(prefix="four-bench-", dir="/dev/shm")
    env = {**os.environ, **({} if alone else {"OMP_NUM_THREADS": "1", "OPENBLAS_NUM_THREADS": "1"})}
    bound = lambda: resource.setrlimit(resource.RLIMIT_AS, (24 << 30, 24 << 30))
    pin = ["taskset", "-c", str(core)] if core is not None else []
    began = time.perf_counter()
    try: done = subprocess.run(pin + command(program, deck, alone), cwd=d, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=limit, preexec_fn=bound)
    except subprocess.TimeoutExpired: shutil.rmtree(d); raise RuntimeError(f"over the limit of {limit} s")
    took = time.perf_counter() - began
    raws = [f for f in os.listdir(d) if f.endswith(".raw")]
    if len(raws) != 1 or done.returncode:
        shutil.rmtree(d)
        said = (done.stdout + done.stderr).decode(errors="replace").splitlines()
        raise RuntimeError(f"exit {done.returncode}: " + " | ".join([l.strip() for l in said if re.search(r"too small|abort|rror\b|NOT COMPLETE|fail", l)][:2] or said[-2:])[:200])
    return took, os.path.join(d, raws[0])


def table(path, watch):
    """(axis, {node: values}) of the last plot of a binary raw file; complex values as two columns, `node` and `node!`."""
    data, at, found = open(path, "rb").read(), 0, None
    while (head := data.find(b"Binary:\n", at)) >= 0:
        text = data[at:head].decode(errors="replace")
        count, rows = (int(re.search(rf"No\. {k}: *(\d+)", text)[1]) for k in ("Variables", "Points"))
        both = 2 if "complex" in re.search(r"Flags: *(.*)", text)[1].lower() else 1
        names = [re.sub(r"^v\((.*)\)$", r"\1", l.split("\t")[2].lower()) for l in text.split("Variables:")[-1].splitlines() if l.startswith("\t")]
        at = head + 8 + 8 * count * both * rows
        found = array.array("d", data[head + 8:at]), names, count * both, both
    values, names, width, both = found
    column = lambda n, part=0: values[names.index(n) * both + part::width]
    return column(names[0]), {**{n: column(n) for n in watch}, **({n + "!": column(n, 1) for n in watch} if both == 2 else {})}


def sampled(path, watch, stop):
    """The wanted columns at GRID + 1 equal instants up to `stop`, or as they stand where the axis is no time."""
    axis, columns = table(path, watch)
    shutil.rmtree(os.path.dirname(path))
    if not stop: return {n: list(v) for n, v in columns.items()}
    if axis[-1] < stop * (1 - 1e-9): raise RuntimeError(f"it ends at {axis[-1]:g} of {stop:g} s")
    out, places = {}, []
    for k in range(GRID + 1):
        t = min(max(stop * k / GRID, axis[0]), axis[-1])
        i = min(max(bisect.bisect_right(axis, t), 1), len(axis) - 1)
        places.append((i, (t - axis[i - 1]) / (axis[i] - axis[i - 1]) if axis[i] > axis[i - 1] else 1.0))
    for n, v in columns.items(): out[n] = [v[i - 1] + (v[i] - v[i - 1]) * part for i, part in places]
    return out


def apart(have, true):
    """(worst node's rms, worst instant) over each node's swing; one point: over the greatest voltage."""
    swing = {n: max(v) - min(v) if len(v) > 1 else 0 for n, v in true.items()}
    most = max(swing.values()) or max(abs(x) for v in true.values() for x in v)
    rms = worst = 0.0
    for n, v in true.items():
        if len(have[n]) != len(v): raise SystemExit(f"{n}: {len(have[n])} points for {len(v)}")
        scale, off = max(swing[n], most / 100) if len(v) > 1 else most, [abs(a - b) for a, b in zip(have[n], v)]
        rms, worst = max(rms, (sum(x * x for x in off) / len(off)) ** 0.5 / scale), max(worst, max(off) / scale)
    return rms, worst


def held(folder, program):
    """(whose careful answer a program is held to, that answer): its own, else the next one's."""
    for p in (program.replace(" klu", ""), "VACASK", "Xyce", "ngspice", "circuit-spice"):
        with open(f"{folder}/careful-{p}.json", encoding="utf-8") as f: answer = json.load(f)
        del answer["netlist"]
        if "no answer" not in answer: return p, answer
    raise SystemExit("no program has a careful run")


def careful(folder, stop, watch, equal):
    """Each program's careful answer, once, kept as JSON, and for `equal` the reltol each needs; run under busy.sh."""
    def one(program):
        path, netlist_of = f"{folder}/careful-{program.replace(' klu', '')}.json", hashlib.md5(open(f"{folder}/fine/{program}", "rb").read()).hexdigest()
        if os.path.exists(path) and json.load(open(path, encoding="utf-8")).get("netlist") == netlist_of: return
        try:
            took, raw = run(program, f"{folder}/fine/{program}", limit=20_000)  # ngspice's by KLU, whose answer is the other solver's
            answer = sampled(raw, watch, stop)
            print(f"careful {program}: about {took:.0f} s with others beside it", flush=True)
        except RuntimeError as e:
            answer = {"no answer": str(e)}
            print(f"careful {program}: {e}", flush=True)
        with open(path, "w", encoding="utf-8") as f: json.dump({"netlist": netlist_of, **answer}, f)
    def fits(program):
        for tol in LADDER:
            try: rms = apart(sampled(run(program, f"{folder}/{tol}/{program}")[1], watch, stop), held(folder, program)[1])[0]
            except RuntimeError as e: print(f"{program} at reltol {tol}: {e}", flush=True); continue
            print(f"{program} at reltol {tol}: rms error {rms:.1e}", flush=True)
            if rms <= float(equal): return program, tol
        return program, None
    with ThreadPoolExecutor(3) as pool:
        list(pool.map(one, [p for p in PROGRAMS if p != "ngspice"]))
        if equal:
            with open(f"{folder}/equal-{equal}.json", "w", encoding="utf-8") as f: json.dump(dict(pool.map(fits, PROGRAMS)), f)


def turn(folder, chosen, first, alone, keep, without):
    """One turn of all but `without`, run under timed.sh: a line of JSON a program. The order moves on by one a turn."""
    names = [p for p in PROGRAMS if chosen[p] and p not in without]
    names = names[first % len(names):] + names[:first % len(names)]
    core = None if alone else (os.environ.get("CPUS") or "0").split("-")[0]
    raws = {}
    for p in names:
        start, raw = run(p, f"{folder}/start/{p}", alone, core=core)
        shutil.rmtree(os.path.dirname(raw))
        try: took, raws[p] = run(p, f"{folder}/{chosen[p]}/{p}", alone, TURN_LIMIT, core)
        except RuntimeError as e: print(json.dumps({"program": p, "no answer": str(e)}), flush=True); continue
        print(json.dumps({"program": p, "seconds": took, "start": start}), flush=True)
    with open(keep, "w", encoding="utf-8") as f: json.dump(raws, f)


def write(folder, c, watch):
    os.makedirs(folder, exist_ok=True)
    for p in PROGRAMS:
        with open(f"{folder}/{p}", "w", encoding="utf-8") as f: f.write(netlist(c, watch, p))


def main():
    words = [w for w in sys.argv[1:] if "=" not in w]
    told = {"reltol": FAST["reltol"], "equal": "", "turns": "3", **dict(w.split("=", 1) for w in sys.argv[1:] if "=" in w)}
    if words[:1] == ["list"]: return print("\n".join(f"{n:9} {', '.join(f'{s:,}' for s in c[1])}: {c[2]}" for n, c in CIRCUITS.items()))
    if words[:1] == ["check"]: return check()
    name, size, trial, equal = words[0], int(words[1]), "trial" in words, told["equal"]
    span, part = CIRCUITS[name][3], CIRCUITS[name][4]
    stop, folder = span(size)[1] if span else None, f"{STORE}/{name}-{size}"
    load = lambda file: json.load(open(f"{folder}/{file}.json", encoding="utf-8"))
    choice = lambda: load(f"equal-{equal}") if equal else dict.fromkeys(PROGRAMS, told["reltol"])
    if "--careful" in words: return careful(folder, stop, load("watch"), equal)
    if "--turn" in words: return turn(folder, choice(), int(told["first"]), told["alone"] == "1", told["keep"], told["without"].split(","))

    c, watch = circuit(name, size, FINE_OF.get(name, FINE), part)
    write(folder + "/fine", c, watch)
    for tol in LADDER if equal else [told["reltol"]]: write(f"{folder}/{tol}", *circuit(name, size, {**FAST, "reltol": tol}))
    import sprack
    empty = sprack.Circuit("one resistor", dialect="ngspice"); empty.V("a", "a", 0, 1); empty.R("a", "a", 0, "1k"); empty.op()
    write(folder + "/start", empty, ["a"])
    with open(folder + "/watch.json", "w", encoding="utf-8") as f: json.dump(watch, f)

    me = [sys.executable, os.path.abspath(__file__), name, str(size), "reltol=" + told["reltol"], "equal=" + equal]
    subprocess.run([BUILD + "/busy.sh", *me, "--careful"], check=True)
    if "ready" in words: return
    chosen, true = choice(), {p: held(folder, p) for p in PROGRAMS}
    ours_is, why = os.path.basename(os.path.dirname(os.path.realpath(os.environ["SPRACK_CIRCUIT_SPICE"]))), {}  # why: who had no answer in a turn runs in none after it
    for alone in (False, True):
        seconds, starts, raws, state = {p: [] for p in PROGRAMS}, {p: [] for p in PROGRAMS}, {}, "ALONE"
        for t in range(1 if trial else int(told["turns"])):
            for _ in range(3):
                keep = tempfile.mktemp(prefix="four-bench-", dir="/dev/shm")
                queue = [BUILD + "/busy.sh"] if trial else [BUILD + "/timed.sh"] + (["all"] if alone else [])
                done = subprocess.run([*queue, *me, "--turn", f"first={t}", f"alone={alone:d}", "keep=" + keep, "without=" + ",".join(why)], capture_output=True, text=True)
                if done.returncode: raise SystemExit(done.stdout[-1500:] + done.stderr[-1500:])
                for raw in raws.values(): shutil.rmtree(os.path.dirname(raw), ignore_errors=True)
                raws = json.load(open(keep, encoding="utf-8")); os.remove(keep)
                state = "TRIAL" if trial else "ALONE" if "\nALONE" in done.stdout else "DISTURBED"
                if state != "DISTURBED": break
            for line in map(json.loads, (l for l in done.stdout.splitlines() if l.startswith("{"))):
                if "no answer" in line: why[line["program"]] = line["no answer"]
                else: seconds[line["program"]].append(line["seconds"]); starts[line["program"]].append(line["start"])
            if state == "DISTURBED": break
        print(f"\n{name} {size:,}, {'error under ' + equal if equal else 'reltol ' + told['reltol']}, {'as each does by itself' if alone else 'one core'}, {max(map(len, seconds.values()))} turns, {state}" + (": do not believe these times" if state != "ALONE" else ""))
        print(f"{'':14}{'reltol':>8}{'seconds':>10}{'start':>8}{'over ours':>11}{'rms error':>11}{'worst':>10}{'apart':>10}")
        ours = statistics.median(seconds["circuit-spice"]) if seconds["circuit-spice"] else float("nan")
        for p in PROGRAMS:
            if p not in raws: print(f"{p:14}{chosen[p] or 'none':>8}  no answer: {why.get(p, 'no reltol of the ladder is under this error')}"); continue
            s, b = statistics.median(seconds[p]), statistics.median(starts[p])
            whose, answer = true[p]
            (rms, worst), away = apart(sampled(raws[p], watch, stop), answer), apart(answer, true["ngspice"][1])[0]
            print(f"{p:14}{chosen[p]:>8}{s:>10.3f}{b:>8.3f}{s / ours:>11.2f}{rms:>11.1e}{worst:>10.1e}{away:>10.1e}" + (f"  held to {whose}'s careful run, having none" if whose != p.replace(" klu", "") else ""))
            if state == "ALONE":
                with open(HERE + "/bench.tsv", "a", encoding="utf-8") as f:
                    if not f.tell(): f.write("when\tours\tcircuit\tsize\treltol\tequal\tcores\tprogram\tseconds\tleast\tmost\tstart\trms\tworst\tapart\theld to\n")
                    f.write("\t".join([time.strftime("%Y-%m-%d %H:%M"), ours_is, name, str(size), chosen[p], equal, "itself" if alone else "one core", p, f"{s:.4f}", f"{min(seconds[p]):.4f}", f"{max(seconds[p]):.4f}", f"{b:.4f}", f"{rms:.3g}", f"{worst:.3g}", f"{away:.3g}", whose]) + "\n")


def check():
    """The circuits written here are the suite's at its sizes: the same devices, nodes and values, line by line, as SPRack writes the suite's own deck for ngspice."""
    sys.path.insert(0, os.environ["SPRACK"] + "/tests")
    import _src, sprack
    number = lambda w: re.sub(r"^([-+]?[\d.]+(?:e[-+]?\d+)?)(meg|[tgkmunpf])?$", lambda m: f"{float(m[1]) * {None: 1, 't': 1e12, 'g': 1e9, 'meg': 1e6, 'k': 1e3, 'm': 1e-3, 'u': 1e-6, 'n': 1e-9, 'p': 1e-12, 'f': 1e-15}[m[2]]:.6g}", w)
    def parts(text, size):
        lines = re.sub(r"\n\+", " ", re.sub(r"(?m)^\*.*\n", "", text.lower().partition("\n")[2])).replace("cload ", f"cl{size} ").splitlines()
        value = {w.split("=")[0]: w.split("=")[1] for l in lines if l.startswith(".param") for w in l.split()[1:]}
        out = []
        for l in lines:
            if not l.strip() or re.match(r"\.(options?|end|param)\b", l): continue
            words = [number(value.get(w.strip("{}"), w)) for w in re.sub(r"[()=]", " ", l).split() if w not in ("dc",)]
            if words[0] == ".tran": words = words[:3]
            out.append(" ".join(sorted(words) if words[0] == ".model" else words))
        return sorted(out)
    bad = 0
    for (name, size), deck in SUITE.items():
        theirs = sprack.translate(open(f"{os.environ['SPRACK_SUITE']}/tests/netlist/stress/{deck}.sp", encoding="utf-8").read(), frm="ngspice", to="ngspice", strict=False)
        a, b = parts(str(circuit(name, size, FAST)[0].netlist("ngspice")), size), parts(str(theirs), size)
        other = [(x, y) for x, y in zip(a, b) if x != y]
        bad += bool(other) or len(a) != len(b)
        print(f"{name} {size:,} against {deck}: {len(a)} lines and {len(b)}, {len(other)} differ", *other[:2])
    sys.exit(bad > 0)


if __name__ == "__main__": main()
