"""drawn.py <circuit-spice> <how many> [first seed]   drawn arrays, run whole (`.option fold=0`) and as they come: every column of every plot against the other.

A cell is drawn from every kind of element the reader has, between its own nodes and a few shared ones, and stands 8 to 40 times; some copies get an odd load, a node begun or held elsewhere, or data of
their own; sources of a cell's own among them, sometimes with another load each. Then one or two analyses, with or without `.save`.
Without time the two answers are one within 1e-5 of the plot's largest, or they are asked again, at tolerances a millionth of SPICE's and with the whole circuit begun at the folded one's operating
point: then they are, or it is a fault. (Until 28 December 3 `reltol` was let pass there, and a diode's `gmin`, once for all it stood for, with it.)
In time they are one within three times `reltol`, or 2% where the points differ, or a careful run of the whole circuit judges: the folded one must not lie further from it than the whole one by over half.
What began at another of its operating points is told apart: the whole circuit begun there with care must stay by it.
A fault too: another exit, plot or column, a number missing on one side, other bytes where nothing folds. Exit 1 with one."""
import collections, os, random, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

PROGRAM, MANY, FIRST = os.path.abspath(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]) if len(sys.argv) > 3 else 0
PERIODIC = 100000  # from this seed on the analyses are of a period, of small signals about one, and of a noise with each source's share
MODELS = """.model n nmos level=54 toxe=2.2n vth0=0.32 k1=0.35 u0=0.028 vsat=1.1e5
.model p pmos level=54 toxe=2.3n vth0=-0.33 k1=0.36 u0=0.0095 vsat=0.9e5
.model o nmos level=1 vto=0.4 kp=100u tox=5n cgso=0.2n cgdo=0.2n lambda=0.02
.model dd d is=1e-14 cjo=10f rs=10
.model qn npn is=1e-16 bf=100 cje=10f cjc=5f tf=10p rb=100
.model sw1 sw vt=0.6 vh=0.05 ron=1k roff=10meg
"""

def drawn(seed):
    r = random.Random(f"fold {seed}"); inner = [f"n{k}_#" for k in range(r.randint(2, 6))]; shared = ["in", "vdd", "s0", "s1", "ck"]
    any_node = lambda: r.choice(inner + inner + shared + ["0"])
    def pair():
        a = r.choice(inner); b = any_node()
        while b == a: b = any_node()
        return a, b
    cell = []
    for k in range(r.randint(3, 10)):
        a, b = pair(); c = any_node(); kind = r.choice("mmmmppodqrrrccgebfhsvil")
        value = r.choice(["1k", "10k", "33k", "100k"]); size = f"w={r.choice([0.5, 1, 2])}u l={r.choice([0.1, 0.2])}u"
        cell.append({"m": f"m{k}_# {a} {c} {b} 0 n {size}", "p": f"mp{k}_# {a} {c} vdd vdd p {size}", "o": f"mo{k}_# {a} {c} {b} 0 o w=5u l=1u", "d": f"d{k}_# {a} {b} dd", "q": f"q{k}_# {a} {c} {b} qn",
                     "r": f"r{k}_# {a} {b} {value}", "c": f"c{k}_# {a} {b} {r.choice([1, 5, 20])}f", "g": f"g{k}_# {a} {b} {c} 0 {r.choice([1, 10])}u", "e": f"e{k}_# x{k}_# 0 {c} 0 {r.choice([-1, 0.5, 2])}\nre{k}_# x{k}_# {a} 5k",
                     "b": f"b{k}_# {a} 0 i=2u*tanh(v({c}))" if c != "0" else f"b{k}_# {a} 0 i=1u*v({a})", "f": f"vf{k}_# {a} y{k}_# 0\nrf{k}_# y{k}_# {b} 20k\nf{k}_# {b} 0 vf{k}_# 0.5", "h": f"vh{k}_# {a} y{k}_# 0\nrh{k}_# y{k}_# {b} 20k\nh{k}_# z{k}_# 0 vh{k}_# 100\nrz{k}_# z{k}_# {a} 50k",
                     "s": f"s{k}_# {a} {b} {c} 0 sw1", "v": f"v{k}_# w{k}_# 0 {r.choice([0, 0.3, 1.2])}\nrv{k}_# w{k}_# {a} {value}", "i": f"i{k}_# {a} 0 {r.choice([1, 5])}u", "l": f"l{k}_# u{k}_# {a} 1u\nrl{k}_# u{k}_# {b} 1k"}[kind])
    if not any(line[0] in "mdqs" for line in cell): cell.append(f"m9_# {inner[0]} in 0 0 n w=1u l=0.1u")
    # Whatever was drawn, no node hangs in the air.
    for node in inner: cell.append(f"rt{node} {node} {r.choice(['0', 'vdd'])} {r.choice(['50k', '200k'])}\nct{node} {node} 0 {r.choice([1, 2, 10])}f")
    copies = r.randint(8, 40); lines = [line.replace("#", str(k)) for k in range(copies) for line in "\n".join(cell).split("\n")]
    while sum(l[0] in "mdqsb" for l in lines) < 50: lines += [line.replace("#", str(copies)) for line in "\n".join(cell).split("\n")]; copies += 1; assert copies < 200
    odd = r.random()
    if odd < 0.3: lines += [f"codd{k} n0_{r.randrange(copies)} 0 {r.choice([1, 3])}f" for k in range(r.randint(1, 4))]
    elif odd < 0.45: lines += [f"rodd{k} n1_{k} s1 {10 + k}k" for k in range(0, copies, 2)]
    elif odd < 0.55: lines += [f"vd{k} e{k} 0 {'1.2' if r.random() < .5 else '0'}\nrd{k} e{k} n0_{k} 30k" for k in range(copies)]
    lines += ["vdd vdd 0 1.2", "vin in 0 dc 0.6 ac 1 pulse(0.2 1.1 0.5n 0.1n 0.1n 1.5n 4n)", "vck ck 0 pulse(0 1.2 1n 50p 50p 1n 2n)", "rs0 s0 0 2k", "cs0 s0 0 50f", "rs1 s1 vdd 5k", "cs1 s1 0 20f"]
    asked = r.sample([".tran 20p 5n", ".tran 20p 5n", ".tran 20p 5n uic", ".dc vin 0 1.2 0.05", ".ac dec 3 1meg 10g", ".tf v(s0) vin", ".noise v(s0) vin dec 2 1k 1g", ".op", ".dc vdd 0 1.2 0.1", f".tf v(n0_3) vin"], r.randint(1, 2))
    if r.random() < 0.2: lines.append(f".nodeset v(n0_{r.randrange(copies)})=0.4")
    if r.random() < 0.2: lines += [f".ic v(n0_{k})=0.4" for k in range(r.choice([1, copies]))]
    if r.random() < 0.4: asked.append(".save " + r.choice(["v(s0) v(n0_1) v(n1_2)", "v(s1) v(n0_0) i(vdd)", "all", "v(n1_7) @m0_3[id]"]))
    if seed >= PERIODIC:
        # The sources' own period is 4 ns; half of the decks have sines in their place, which harmonics hold.
        sweep = "dec 1 1meg 100meg"
        asked = r.choice([[".hb 250meg 7"], [".hb 250meg 7", f".hbac {sweep}"], [".hb 250meg 7", f".hbnoise v(s0) vin {sweep}"], [".pss 250meg 200"], [f".pac 250meg {sweep} 2"], [f".pnoise v(n0_3) vin {sweep} 250meg"], [f".noise v(s0) vin {sweep} 1"]])
        if r.random() < 0.5: lines = [re.sub(r"pulse\(0\.2.*", "sin(0.6 0.4 250meg)", re.sub(r"pulse\(0 1\.2.*", "sin(0.6 0.6 500meg)", l)) for l in lines]
    return "* drawn\n" + MODELS + "\n".join(lines + asked) + "\n.end\n"

def run(text, folder, tag):
    at = f"{folder}/{tag}"; os.mkdir(at); open(at + "/a.cir", "w").write(text)
    try: done = subprocess.run([PROGRAM, "a.cir", "threads=1", "out=o.csv"], cwd=at, capture_output=True, text=True, timeout=300)
    except subprocess.TimeoutExpired: return "late", [], None
    plots = []
    for k in range(1, 9):
        path = f"{at}/o.csv" + (f".{k}" if k > 1 else "")
        if not os.path.exists(path): break
        lines = open(path).read().strip().split("\n"); plots.append((lines[0].lower().split(","), [[float(x) for x in l.split(",")] for l in lines[1:]]))
    open(at + "/said", "w").write(done.stdout + done.stderr); folded = re.search(r"folded: (\d+) \S+ .* as (\d+)", done.stdout)
    return done.returncode, plots, folded and (int(folded[1]), int(folded[2]))

def at_times(plot, column, times):
    rows = plot[1]; out = []; k = 0
    for t in times:
        while k + 2 < len(rows) and rows[k + 1][0] < t: k += 1
        (t0, a), (t1, b) = ((rows[k + d][0], rows[k + d][column]) for d in (0, 1)); out.append(a if t1 == t0 or t <= t0 else b if t >= t1 else a + (b - a) * (t - t0) / (t1 - t0))
    return out

def one(seed):
    text = drawn(seed); first, rest = text.split("\n", 1)
    with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="fold.") as folder:
        a, pa, _ = run(first + "\n.option fold=0\n" + rest, folder, "whole"); b, pb, sizes = run(text, folder, "folded"); kind = "folded" if sizes else "whole"
        # Without an answer the folded run is made again whole, which takes the time of both.
        if b == "late" and a == 0: return seed, "FAULT", "folded it has no end in time"
        if "late" in (a, b): return seed, "late", "folded too" if a == b else "whole alone" if a == "late" else "folded, and no answer whole"
        if a != b: return seed, "FAULT", f"exit {a} whole, {b} folded"
        if a == 2: return seed, "refused", ""
        if len(pa) != len(pb): return seed, "FAULT", f"{len(pa)} plots, {len(pb)}"
        worst = loose = (0, "")
        for (ha, ra), (hb, rb) in zip(pa, pb):
            if ha != hb: return seed, "FAULT", "columns " + " ".join(sorted(set(ha) ^ set(hb))[:4])
            if not sizes and repr(ra) != repr(rb): return seed, "FAULT", "nothing folded and other numbers"
            is_time = ha[0] == "time" and len(ra) > 1 and ".pss" not in text; same = len(ra) == len(rb) and (not is_time or all(abs(x[0] - y[0]) <= 1e-9 * abs(x[0]) for x, y in zip(ra, rb)))
            if not same and not is_time: return seed, "FAULT", f"{len(ra)} points, {len(rb)}"
            if not ra: continue
            volts = [k for k, h in enumerate(ha) if h.startswith("v(")]; largest = max((abs(row[k]) for row in ra for k in volts), default=1) or 1
            for k, name in enumerate(ha):
                # The two parts of a phasor and what a huge resistance leaves of a current say little by themselves.
                if name.endswith("impedance") or name.startswith("i(") and max(abs(row[k]) for row in ra) < 1e-9: continue
                wa = [row[k] for row in ra]; wb = [row[k] for row in rb] if same else at_times((hb, rb), k, [row[0] for row in ra])
                if any((x != x) != (y != y) for x, y in zip(wa, wb)): return seed, "FAULT", f"no number of {name}"
                apart = max((abs(x - y) for x, y in zip(wa, wb) if x == x), default=0); other = k ^ 1 if ha[0] == "frequency_re" else k
                # A share of a noise, and what rounding leaves of one, goes by the whole noise.
                loudest = ha.index("onoise_spectrum") if name.startswith("onoise") and "onoise_spectrum" in ha and "integral" not in name else k
                size = largest if k in volts else max(abs(row[loudest]) for row in ra) or 1 if loudest != k or name == "onoise_spectrum" else max(max(abs(row[way]) for row in ra for way in (k, other)), 1e-8)
                bound = 0.02 * size if not same else (3e-3 if is_time else 1e-5) * size + (3e-5 if is_time else 1e-7) * (k in volts)
                if is_time: worst = max(worst, (apart / bound, f"{name} {apart:.3g} of {size:.3g}, {len(ra)}/{len(rb)} points"))
                elif apart > bound: loose = max(loose, (apart / size, f"{name} {apart:.3g} of {size:.3g} in {ha[0]}"))
        if loose[1]:
            # BSIM4's charges jump by some percent where a channel's volts change sign, so where a drain is level with its source a rounding decides: a few picoamperes into every node of a cell do instead.
            nudges = "".join(f"inudge{k}_{c} 0 n{k}_{c} {int(k) + 1}p\n" for k, c in sorted(set(re.findall(r"\bn(\d+)_(\d+)\b", text))))
            still = re.sub(r"(?m)^\.(tran|op|save|ic).*\n", "", text).replace("* drawn\n", "* drawn\n.option reltol=1e-9 vntol=1e-14 abstol=1e-18\n.op\n" + nudges)
            _, pb, _ = run(still, folder, "still"); plot = next((p for p in pb if p[0][0] == "v(v-sweep)" and p[1]), pb[0] if pb else ([], []))
            at = [(h, v) for h, v in zip(plot[0], plot[1][0]) if h.startswith("v(") and h != "v(v-sweep)"] if plot[1] else []
            begun = ".option fold=0\n.nodeset " + " ".join(f"{h}={v:.17g}" for h, v in at) + "\n.end\n"
            _, pa, _ = run(still.replace(".end\n", begun), folder, "begun"); most = 0
            # A `.pac` takes harmonics until its answer stands, or no period is found: with how many, the reader says.
            taken = [re.findall(r"solved with (\d+) harmonics", open(f"{folder}/{tag}/said").read()) for tag in ("whole", "folded")]
            if taken[0] != taken[1]: return seed, "other harmonics", f"{loose[1]}, {' '.join(taken[0]) or 'as asked'} whole, {' '.join(taken[1]) or 'as asked'} folded"
            if len(pa) != len(pb) or not at: return seed, "FAULT", loose[1] + ", and nothing at tight tolerances"
            for (h, ra), (_, rb) in zip(pa, pb):
                size = max((abs(row[k]) for row in ra for k, name in enumerate(h) if name.startswith("v(")), default=1) or 1
                for k, name in enumerate(h):
                    if name.startswith(("transfer", "onoise_spectrum")): size = max(abs(row[k]) for row in ra) or 1
                    elif not name.startswith("v("): continue
                    most = max([most] + [abs(x[k] - y[k]) / size for x, y in zip(ra, rb)])
            if most > 1e-5: return seed, "FAULT", f"{loose[1]}; at tight tolerances, begun at one point, {most:.3g} of the largest"
            if worst[0] <= 1: return seed, "one when asked tightly", loose[1]
        if worst[0] <= 1: return seed, kind, worst[1]
        # Two answers of one program part so far where its own steps do; a careful run judges.
        careful = lambda text: re.sub(r"(?m)^\.tran 20p 5n", ".option reltol=1e-6 vntol=1e-9 abstol=1e-15 fold=0\n.tran 20p 5n 0 1p", text)
        _, pc, _ = run(careful(text), folder, "fine")
        _, nudged, _ = run(re.sub(r"(?m)^\.tran 20p 5n", ".option reltol=0.000999 fold=0\n.tran 20p 5n", text), folder, "nudged")
        # Where that has no end, how far the whole circuit parts from itself with the last digit of `reltol` another; and one that runs away, to 1e16 V, is as far as that from the careful run too.
        if any(plot[0][0] == "time" and (not plot[1] or plot[1][-1][0] < 4.999e-9) for plot in pc): pc = nudged
        far = [max(away(pa, pc), away(nudged, pc)), away(pb, pc)]; said = f"{worst[1]}; rms from a careful run {far[0]:.3g} whole, {far[1]:.3g} folded"
        if far[1] <= 1.5 * far[0] + 1e-5: return seed, kind, said
        # Or it began at another operating point: the whole circuit, begun there and run with care, says whether that is one.
        _, all_volts, _ = run(re.sub(r"(?m)^\.save.*\n", "", text), folder, "volts"); first = next((plot for plot in all_volts if plot[0][0] == "time" and plot[1]), None)
        if not first: return seed, "FAULT", said
        begun = ".nodeset " + " ".join(f"{h}={v:.17g}" for h, v in zip(first[0], first[1][0]) if h.startswith("v(")) + "\n.end\n"
        _, pc, _ = run(careful(text).replace(".end\n", begun), folder, "there"); there = away(pb, pc)
        return seed, "another point" if there <= 1.5 * far[0] + 1e-5 else "FAULT", f"{said}, {there:.3g} from one begun where it began"

def away(mine, careful):
    """The largest root mean square, over the volts of the runs in time, of how far `mine` is from `careful` at the times of the latter."""
    most = 0
    for (h, rows), (_, truth) in zip(mine, careful):
        if h[0] != "time" or len(rows) < 2 or len(truth) < 2: continue
        for k, name in enumerate(h):
            if name.startswith("v("): most = max(most, sum((x - row[k]) ** 2 for x, row in zip(at_times((h, rows), k, [row[0] for row in truth]), truth)) / len(truth))
    return most ** .5

def main():
    counts = collections.Counter()
    with ThreadPoolExecutor(int(os.environ.get("AT_ONCE", "6"))) as pool:
        for seed, verdict, said in pool.map(one, range(FIRST, FIRST + MANY)):
            counts[verdict] += 1
            if verdict not in ("folded", "whole", "refused") or "careful" in said: print(seed, verdict, said, flush=True)
    print(dict(counts)); sys.exit(1 if counts["FAULT"] else 0)

if __name__ == "__main__": main()
