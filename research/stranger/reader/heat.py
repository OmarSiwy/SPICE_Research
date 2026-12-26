"""The node of a transistor's own temperature on an `N` card: named, left out, at ground, with a resistor, a capacitor or a source on it, shared by two, by a hot and a cold one, handed out of a subcircuit, and three of one card at different powers.
OURS=<circuit-spice> NG=<ngspice with OSDI> OSDI=<folder of our own .va files compiled by openvaf> [BEFORE=<circuit-spice>] heat.py [draws, 3] [a word of the model]     a minute or two, through busy.sh
Asked by .op, .dc, .tran, .ac and .noise, at 27 and 85 degrees, with cards that heat themselves and cards that do not. Four oracles:
- ngspice with our own Verilog-A through another compiler: a thousandth of the largest, of each value for noise.
- the card on its own letter, Q or M, which has no word for that node and heats itself: the same bits as the N that leaves it out.
- of a cold card, the same deck with the word taken out: it feels nothing of that node, wherever it leads.
- BEFORE, where the node was named or grounded and it had an answer: the same bytes, for only the left-out node was wrong.
What a program refuses is counted by its words, and is a fault only where ngspice answers and the letter's form does too. Exit 1: a fault."""
import bisect, collections, math, os, random, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

OURS, NG, OSDI, BEFORE = os.environ["OURS"], os.environ["NG"], os.environ["OSDI"], os.environ.get("BEFORE")
# The name on our card, the module's name in ngspice, the file, the letter with its type, and what a cold card says, then a hot one.
MODELS = {
    "hicuml2va": ("hicuml2va", "hicumL2_v320", "q", "flsh=0", "flsh={flag} rth={rth:.4g} cth={cth:.4g}", (2000, 20000)),
    "npn level=8 flcomp=2.4": ("hicuml2va", "hicumL2_v320", "q", "flsh=0", "flsh={flag} rth={rth:.4g} cth={cth:.4g}", (2000, 20000)),
    "nmos level=72": ("bsimcmg_va", "bsimcmg", "m", "shmod=0", "shmod=1 rth0={small:.4g} cth0={cth0:.4g}", (1e4, 1e5)),
    "bsimcmg_va": ("bsimcmg_va", "bsimcmg", "m", "shmod=0", "shmod=1 rth0={small:.4g} cth0={cth0:.4g}", (1e4, 1e5)),
    "psp103tva": ("psp103tva", "psp103t", "m", "rtho=0", "rtho={rth:.4g} ctho={cth:.4g}", (1e4, 1e5)),
    "psp104tva": ("psp104tva", "psp104t", "m", "rtho=0", "rtho={rth:.4g} ctho={cth:.4g}", (1e4, 1e5)),
    "l_utsoi": ("l_utsoi", "L_UTSOI_102", "m", "swshe=0", "swshe=1 rth={rth:.4g} cth={cth:.4g} rtho={rth:.4g} ctho={cth:.4g} rthl=0 rthw=0 rthlw=0", (2e5, 2e6)),
    "hicuml0va": ("hicuml0va", "hicumL0_v2p1p0", "q", "flsh=0", "flsh=1 rth={rth:.4g} cth={cth:.4g}", (2000, 20000)),
    "bjt505t_va": ("bjt505t_va", "bjt505t", "q", "rth=1e-6 cth=0", "rth={rth:.4g} cth={cth:.4g}", (2000, 20000)),
    "asmesd": ("asmesd", "asmesd", "", "shmod=0", "shmod={flag} rth0={rth:.4g} cth0={cth:.4g}", (2000, 20000)),
    "asmesd_dio": ("asmesd_dio", "asmesd_dio", "", "shmod=0", "shmod={flag} rth0={rth:.4g} cth0={cth:.4g}", (2000, 20000)),
    "r3_cmc": ("r3_cmc", "r3_cmc", "", "rsh=200 gth0=1e6", "rsh=200 gth0={gth:.4g} cth0={cth:.4g}", (1e4, 2e5)),
}
SIZE = {"psp103tva": " w=10u l=0.1u", "psp104tva": " w=10u l=0.1u", "l_utsoi": " w=1u l=0.05u", "r3_cmc": " w=1u l=5u"}
NODES = {"r3_cmc": 3, "asmesd": 3, "asmesd_dio": 2}  # before the temperature; four else
WAYS = ("left out", "named", "grounded", "resistor", "capacitor", "warmer", "shared", "shared with the other kind", "inside, left out", "inside, named", "handed out", "handed out, resistor", "three, left out", "three, named", "three, mixed", "from inside, three")


def draw(model, hot, way, seed):
    """The cards but for `.model x`, its type to be put in; what is to be read; and the letter's own form, or nothing where it has no word for the way."""
    r = random.Random(f"heat {model} {hot} {seed}")
    word, _, letter, cold, warm, range_ = MODELS[model]
    rth = 10 ** r.uniform(*(math.log10(x) for x in range_))
    card = (warm if hot else cold).format(flag=r.choice((1, 2)), rth=rth, cth=r.uniform(0.5, 5) * 1e-9 / rth, gth=1 / rth, small=r.uniform(0.01, 0.2), cth0=10 ** r.uniform(-6, -4))
    bipolar, resistor, count = letter == "q" or word == "asmesd", word == "r3_cmc", NODES.get(word, 4)
    high = {"hicuml2va": 1.5, "bsimcmg_va": 1.0, "l_utsoi": 1.0, "r3_cmc": 3.0}.get(word, 1.2) * r.uniform(0.8, 1.2)
    size = SIZE.get(word, "")
    load, below = (r.uniform(20, 100), r.uniform(20, 60)) if bipolar else (r.uniform(50, 500), 0)
    cards, read = [f"vb b 0 dc {0.85 if bipolar else 0 if resistor else 0.8 * high:.4g} ac 1 pulse({0.7 if bipolar else 0} {0.9 if bipolar else high:.4g} 1n 1n 1n 3n 10n)"], []

    def device(k, node, at="", model="x"):
        """One transistor with its own supply and load, its base or gate behind a divider so that each has another power; `node` is the temperature's word on the card."""
        drive = f"b{k}"
        cards.extend([f"vc{k} h{k} b {0.4 - 0.1 * k:.4g}" if count == 2 else f"vc{k} h{k} 0 {high:.4g}", f"rc{k} h{k} c{k} {load:.4g}", f"e{k} {drive} 0 b 0 {1 - 0.06 * (k - 1):.4g}"] + ([f"re{k} e{k}x 0 {below:.4g}"] if below else []))
        source = f"e{k}x" if below else "0"
        nodes = [f"c{k}", source] if count == 2 else [f"c{k}", drive, "0"] if resistor else [f"c{k}", drive, source, "0"][:count]
        read.extend([f"i(vc{k})", f"v(c{k})"])
        if at:
            cards.append(f"x{k} {' '.join(nodes)} {node} {at}".replace("  ", " "))
        else:
            cards.append(f"n{k} {' '.join(nodes)} {node} {model}{size}".replace("  ", " "))

    inner = {2: "a z", 3: "a g z", 4: "a g y z"}[count]
    whole = lambda name, ports, node, more="": cards.append(f".subckt {name} {inner} {ports}\nn1 {inner} {node} x{size}\n{more}.ends")
    ohms = f"{rth * r.uniform(0.3, 3):.4g}"
    own = None
    if way == "left out":
        device(1, "")
        own = "1"
    elif way == "named":
        device(1, "t")
    elif way == "grounded":
        device(1, "0")
    elif way == "resistor":
        device(1, "t"), cards.append(f"rt t 0 {ohms}")
    elif way == "capacitor":
        device(1, "t"), cards.append(f"ct t 0 {r.uniform(0.5, 5) * 1e-9 / rth:.4g}")
    elif way == "warmer":
        device(1, "t"), cards.append("vt t 0 15")
    elif way == "shared":
        device(1, "t"), device(2, "t")
    elif way == "shared with the other kind":  # a hot one beside a cold one
        device(1, "t"), device(2, "t", model="y"), cards.insert(0, f".model y TYPE {cold if hot else warm.format(flag=1, rth=rth, cth=1e-9 / rth, gth=1 / rth, small=0.05, cth0=1e-5)}")
    elif way == "inside, left out":
        whole("s", "", ""), device(1, "", "s")
    elif way == "inside, named":
        whole("s", "", "t"), device(1, "", "s")
    elif way == "handed out":
        whole("s", "t", "t"), device(1, "t", "s")
    elif way == "handed out, resistor":
        whole("s", "k", "k"), device(1, "t", "s"), cards.append(f"rt t 0 {ohms}")
    elif way == "three, left out":
        for k in (1, 2, 3):
            device(k, "")
        own = "123"
    elif way == "three, named":
        for k in (1, 2, 3):
            device(k, f"t{k}")
    elif way == "three, mixed":
        device(1, ""), device(2, "t"), device(3, "0")
    elif way == "from inside, three":
        whole("s", "", "")
        for k in (1, 2, 3):
            device(k, "", "s")
    read += [f"v({node})" for node in ("t", "t1", "t2", "t3") if way != "inside, named" and re.search(rf"(?m)^[nx]\d .*\b{node}\b", "\n".join(cards))]
    text = f".model x TYPE {card}\n" + "\n".join(cards) + "\n"
    form = re.sub(r"(?m)^n(\d)", rf"{letter}\1", text) if own and letter else None
    return text, read, form


def analyses(model):
    top = 0.9 if MODELS[model][2] == "q" or model == "asmesd" else 1.0
    return ("op", f"dc vb {0.6 if top == 0.9 else 0} {top} {0.05 if top == 0.9 else 0.125}", "tran 20p 12n 0 5p", "ac dec 2 10k 10g", "noise v(c1) vb dec 1 10k 1g")


def ours(program, text, analysis, celsius, kind):
    """The columns by name, or the words of a refusal."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        tight = "reltol=1e-5 abstol=1e-12 vntol=1e-7" if analysis.startswith("tran") else "reltol=1e-6 abstol=1e-14 vntol=1e-9"
        open(folder + "/a.sp", "w").write(f"heat\n{text.replace('TYPE', kind)}.temp {celsius}\n.option {tight}\n.{analysis}\n.end\n")
        try:
            done = subprocess.run([program, "a.sp", "out=a.csv", "threads=1"], cwd=folder, capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            return "no end in 60 s"
        said = done.stdout + done.stderr
        if done.returncode or not os.path.exists(folder + "/a.csv"):
            return next((re.sub(r"^\S+ ", "", line) for line in said.split("\n") if re.search("refused|COMPLETE", line)), f"exit {done.returncode}")
        lines = open(folder + "/a.csv").read().split("\n")
        return {name: list(column) for name, column in zip(lines[0].split(","), zip(*(line.split(",") for line in lines[1:] if line)))}


def theirs(text, read, analysis, celsius, model):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        tight = "reltol=1e-5 abstol=1e-12 vntol=1e-7" if analysis.startswith("tran") else "reltol=1e-6 abstol=1e-14 vntol=1e-9"
        name, file = MODELS[model][:2]
        asked = " ".join(f"real({one}) imag({one})" if analysis.startswith("ac") else one for one in read)
        plot = "setplot noise1\n" if analysis.startswith("noise") else ""
        open(folder + "/.spiceinit", "w").write("set num_threads=1\n")
        open(folder + "/n.sp", "w").write(f"heat\n{text.replace('TYPE', name)}.temp {celsius}\n.control\npre_osdi {OSDI}/{file}.osdi\nset wr_singlescale\nset numdgt=12\noption {tight}\n{analysis}\n{plot}wrdata n.txt {asked}\n.endc\n.end\n")
        try:
            done = subprocess.run([NG, "-b", "n.sp"], cwd=folder, capture_output=True, text=True, timeout=60, errors="replace")
        except subprocess.TimeoutExpired:
            return "no end in 60 s"
        if "singular matrix" in done.stdout + done.stderr:  # a cold card leaves its named node to nobody there, and what follows is luck
            return "singular"
        if not os.path.exists(folder + "/n.txt"):
            return " / ".join(re.findall(r".*(?:rror|failed|nknown).*", done.stdout + done.stderr)[:2])[:150] or "nothing"
        return [[float(value) for value in line.split()] for line in open(folder + "/n.txt") if line.strip()]


def apart(found, due, read, analysis):
    """The furthest that a column is off, in parts of its largest; of each value for noise; and which."""
    wide, worst = 2 if analysis.startswith("ac") else 1, (0.0, "")
    columns = list(found)
    scale = [float(value) for value in found[columns[0]]] if not analysis.startswith("op") else [0.0]
    for k, one in enumerate(read):
        here = [name for name in columns if name.startswith(one)][:wide]
        if len(here) < wide:
            return float("inf"), f"no column {one}"
        mine = [[float(value) for value in found[name]] for name in here]
        other = [[row[1 + k * wide + part] for row in due] for part in range(wide)] if len(due[0]) > 1 + k * wide else None
        if other is None:
            return float("inf"), f"ngspice has no {one}"
        if analysis.startswith("tran"):
            times = [row[0] for row in due]
            def at(x, y, t):
                j = min(max(bisect.bisect_left(x, t), 1), len(x) - 1)
                return y[j - 1] + (y[j] - y[j - 1]) * (t - x[j - 1]) / (x[j] - x[j - 1])
            moments = [times[-1] * j / 300 for j in range(301)]
            mine, other = [[at(scale, mine[0], t) for t in moments]], [[at(times, other[0], t) for t in moments]]
        if len(mine[0]) != len(other[0]):
            return float("inf"), f"{len(mine[0])} points, {len(other[0])} in ngspice"
        a, b = ([complex(*pair) for pair in zip(*side)] if wide == 2 else side[0] for side in (mine, other))
        largest = max(abs(value) for value in b)
        off = max((abs(x - y) / (abs(y) if analysis.startswith("noise") else largest) for x, y in zip(a, b)), default=0) if largest > 1e-13 else 0.0
        worst = max(worst, (off, f"{one} of {largest:.3g}"))
    return worst


def main():
    draws, word = int(sys.argv[1]) if len(sys.argv) > 1 else 3, sys.argv[2] if len(sys.argv) > 2 else ""
    jobs = [(model, hot, way, seed, analysis, celsius) for model in MODELS if word in model for hot in (True, False) for way in WAYS for seed in range(draws) for analysis in analyses(model) for celsius in (27, 85)]
    kinds = {model: model for model in MODELS}

    def ask(job):
        model, hot, way, seed, analysis, celsius = job
        text, read, form = draw(model, hot, way, seed)
        if analysis.startswith("noise"):
            read = ["onoise_spectrum"]
        found, due = ours(OURS, text, analysis, celsius, kinds[model]), theirs(text, read, analysis, celsius, model)
        letter = ours(OURS, form, analysis, celsius, {"bsimcmg_va": "nmos level=72"}.get(model, model)) if form else None
        # A cold transistor feels nothing of that node: the same deck with the word taken out of its cards has the same currents.
        without = re.sub(rf"(?m)^(n\d(?: \S+){{{NODES.get(model, 4)}}}) \S+ x\b", r"\1 x", text)
        bare = None if hot or way == "shared with the other kind" or without == text else ours(OURS, without, analysis, celsius, kinds[model])
        return job, text, read, found, due, letter, bare, ours(BEFORE, text, analysis, celsius, kinds[model]) if BEFORE else None

    tally, faults, shown, worst, rises = collections.defaultdict(collections.Counter), 0, collections.Counter(), 0.0, collections.defaultdict(list)
    with ThreadPoolExecutor(8) as pool:
        for (model, hot, way, seed, analysis, celsius), text, read, found, due, letter, bare, before in pool.map(ask, jobs):
            kind = analysis.split()[0]
            bad = []
            if isinstance(due, str):
                verdict = f"ngspice {due[:40]}; here " + ("an answer" if isinstance(found, dict) else re.sub("'[^']*'", "'..'", found)[-90:])
            elif isinstance(found, str):
                verdict = "refused: " + re.sub(r"\d+ nodes", "n nodes", found)[-70:]
                if isinstance(letter, dict) and "is no type of a model" not in found:
                    bad.append(f"refused, and the letter's form is not: {found}")
            else:
                off, what = apart(found, due, read, analysis)
                verdict = "right" if off < 1e-3 else "OFF"
                worst = max(worst, off if off < 1e-3 else 0)
                if hot and way == "named" and kind == "op":
                    rises[model].append(float(found["v(t)"][0]))
                if off >= 1e-3:
                    bad.append(f"off by {off:.2e}, {what}")
            if isinstance(letter, dict) and isinstance(found, dict):
                same = all(found[name] == letter.get(re.sub(r"_n(\d)", rf"_{MODELS[model][2]}\1", name)) for name in found if "#" not in name)
                tally[model, hot, way]["letter: same" if same else "letter: OTHER"] += 1
                if not same:
                    bad.append("not the bits of the letter's own form")
            if isinstance(bare, dict) and isinstance(found, dict):
                told = [name for name in found if name in bare and re.match(r"[iv]\(v?c\d|onoise_spectrum", name)]
                same = told and all(abs(float(x) - float(y)) <= 1e-6 * abs(float(y)) + 1e-15 for name in told for x, y in zip(found[name], bare[name]))
                tally[model, hot, way]["without the word: same" if same else "without the word: OTHER"] += 1
                if not same:
                    bad.append("not as with the word taken out")
            if isinstance(before, dict) and way not in ("left out", "inside, left out", "three, left out", "three, mixed", "from inside, three"):
                tally[model, hot, way]["before: same" if before == found else "before: OTHER"] += 1
                if before != found:
                    bad.append("not the bytes of BEFORE")
            tally[model, hot, way][verdict] += 1
            for words in bad:
                faults += 1
                shown[model, way, words[:12]] += 1
                if shown[model, way, words[:12]] <= 1:
                    print(f"FAULT {model}, {'hot' if hot else 'cold'}, {way}, draw {seed}, {kind} at {celsius}: {words}\n" + "".join(f"      {line}\n" for line in text.strip().split("\n")), end="", flush=True)
    alike = collections.defaultdict(list)
    for (model, hot, way), count in tally.items():
        alike[model, hot, tuple(sorted(count.items()))].append(way)
    for (model, hot, count), ways in alike.items():
        print(f"{model}, {'hot' if hot else 'cold'}: {dict(count)}\n      in: {'; '.join(ways)}")
    print("the hot ones, named, at rest, in K: " + "; ".join(f"{model} {min(up):.3g} to {max(up):.3g}" for model, up in rises.items()))
    print(f"{len(jobs)} questions, {faults} faults; the furthest that counts as right {worst:.1e}")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
