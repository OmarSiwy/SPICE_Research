"""Runs that begin at given volts, by every way there is to step a transient: one step at a time, a window of twelve, a card. Do they begin alike?

    CUDA_VISIBLE_DEVICES=0 busy.sh python3 given.py OURS DRIVER FOLDER [count=110] [first=0] [kind=<name>] [show]

OURS is a `circuit-spice` of every model, DRIVER a `frontend-driver` (it alone can pin a window), or `-` for no window. Each draw has an inverter of BSIM4, without which no card takes a circuit, and beside it one to three
devices of one kind: those with nodes of their own of `research/models/given_start.py`, in turn, a junction straight on its nodes, or a memory cell in one of its states. Every terminal has a capacitor, a resistor
or a source, and volts of its own, by an `.ic` or by the `ic` of its capacitor; the time scale is one of four.
A way is held against the loop at seven times of the run. What is further off than 2 mV and a thousandth is judged by the loop at reltol=1e-6 and a twentieth of the step: FAR is the way that is further from that
than the other by as much and twice as far. NONE stopped, or was ended by a signal, where the loop has an answer. A card that says that it cannot is counted, and no fault.
Exit 1 where a way is FAR or has NONE."""
import bisect, collections, csv, pathlib, random, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "models"))
from given_start import KINDS, MOS  # noqa: E402
NEW = "".join(f".model {n} {n[0]}mos level=54 vth0={v} toxe=1.8n\n" for n, v in (("nch", 0.3), ("pch", -0.35)))
INVERTER = NEW + "mn out in 0 0 nch w=1u l=60n\nmp out in vdd vdd pch w=2u l=60n\n"
MORE = {"junction": ("d{k} a{k} c{k} n", "ac", "d(is=1e-14 cjo=1f)"), "junction that stores": ("d{k} a{k} c{k} n", "ac", "d(is=1e-14 cjo=1f tt=1n)"), "cell": None}
NAMES = [*KINDS, *MORE]
DRIVES = {"m": 1.5, "j": 0.3, "z": 0.3, "q": 0.85, "d": 0.7}
SHARES = (0.001, 0.003, 0.01, 0.03, 0.1, 0.3, 0.9)


def draw(seed):
    """The deck of `seed` without its options, the nodes it is judged by and the kind it is of."""
    dice = random.Random(seed)
    kind = NAMES[seed % len(NAMES)]
    slow = dice.choice((1, 1, 1e2, 1e4))
    text = [f"draw {seed}: {kind}", "vdd vdd 0 1.2", f"vin in 0 pulse(0 1.2 {1e-10 * slow:g} {2e-11 * slow:g} {2e-11 * slow:g} {1e-9 * slow:g} {2e-9 * slow:g})", INVERTER + f"cl out 0 {5e-15 * slow:g}"]
    supply = round(dice.uniform(1, 3), 3)
    text.append(f"vsup sup 0 {supply}")
    by_elements = dice.random() < 0.25
    given = [f"v(vdd)=1.2 v(sup)={supply} v(out)={dice.choice((0, 1.2))}"]
    nodes = ["out"]
    if kind == "cell":
        high, low = dice.sample(("x", "y"), 2)
        load = dice.choice((1e-15, 2e-14))
        text += ["mpx x y vdd vdd pch w=1u l=60n\nmnx x y 0 0 nch w=2u l=60n\nmpy y x vdd vdd pch w=1u l=60n\nmny y x 0 0 nch w=2u l=60n", f"cx x 0 {load:g}\ncy y 0 {load:g}"]
        given = [f"v(vdd)=1.2 v({high})={round(dice.uniform(0.8, 1.2), 3)} v({low})={round(dice.uniform(0, 0.4), 3)}"]
        nodes += ["x", "y"]
        by_elements = False
    else:
        line, terminals, card = (KINDS | MORE)[kind]
        text.append(f".model n {card}")
        conducts = dice.random() < 0.5
        for k in range(1, dice.randint(1, 3) + 1):
            text.append(line.format(k=k))
            base = dice.uniform(0, supply)
            for place, t in enumerate(terminals):
                control = place == (0 if len(terminals) == 2 else 1)
                volts = base + DRIVES[line[0]] * dice.uniform(0.85, 1.15) if conducts and control else base if conducts and place >= 1 else dice.uniform(0, supply)
                if dice.random() < 1 / 6:
                    volts = dice.uniform(0, 3)
                volts = round(volts, 3)
                way = dice.randrange(4)
                if way < 2:
                    text.append(f"r{t}{k} {t}{k} {'sup' if way else '0'} {10 ** dice.uniform(3, 5):g}")
                elif way == 2 and not by_elements and place == len(terminals) - 1:
                    text.append(f"v{t}{k} {t}{k} 0 {volts}")
                text.append(f"c{t}{k} {t}{k} 0 {dice.choice((5e-15, 5e-14, 1e-12)) * slow:g}" + (f" ic={volts}" if by_elements else ""))
                given.append(f"v({t}{k})={volts}")
                nodes.append(f"{t}{k}")
    if not by_elements:
        text.append(".ic " + " ".join(given))
    return "\n".join(text) + "\n", nodes, kind, (5e-12 * slow, 1e-9 * slow)


def table(path, nodes):
    rows = list(csv.reader(path.open()))
    places = [0, *(rows[0].index(f"v({node})") for node in nodes)]
    return [[float(row[place]) for place in places] for row in rows[1:]]


def run(folder, seed, way):
    """The points of `way`, or why there are none."""
    text, nodes, _, (step, end) = draw(seed)
    name = f"{seed}-{way}"
    deck, out = folder / f"{name}.cir", folder / f"{name}.csv"
    out.unlink(missing_ok=True)
    careful = ".options reltol=1e-6 vntol=1e-9 abstol=1e-15 chgtol=1e-18\n" if way == "careful" else ""
    deck.write_text(f"{text}{careful}.tran {step:g} {end:g}{f' 0 {step / 20:g}' if way == 'careful' else ''} uic\n.print tran " + " ".join(f"v({node})" for node in nodes) + "\n.end\n")
    command = [DRIVER, str(deck), "run", "window=12", f"out={out}"] if way == "window" else [OURS, str(deck), f"out={out}", "threads=1", f"evaluate={'cuda' if way == 'card' else 'cpu'}"]
    try:
        done = subprocess.run(command, capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return "no end in 120 s"
    said = done.stdout + done.stderr
    if done.returncode < 0 or done.returncode > 128:
        return f"ended by signal {abs(done.returncode) % 128}"
    refused = re.search(r"refused: (.*)", said)
    if refused:
        return "OFF " + refused[1]
    if done.returncode or re.search("NOT COMPLETE|^failed", said, re.M) or not out.exists():
        return " ".join(re.findall(r"warning: (.*)", said))[-300:] or said[-200:]
    return table(out, nodes)


def at(points, time):
    place = min(max(bisect.bisect(points, [time]), 1), len(points) - 1)
    before, after = points[place - 1], points[place]
    share = (time - before[0]) / (after[0] - before[0])
    return [x + share * (y - x) for x, y in zip(before[1:], after[1:])]


def apart(a, b, end):
    return max(abs(x - y) for share in SHARES for x, y in zip(at(a, share * end), at(b, share * end)))


def judge(folder, seed):
    _, _, kind, (_, end) = draw(seed)
    waves = {way: run(folder, seed, way) for way in ("loop", *WAYS)}
    loop, careful, verdicts = waves["loop"], None, {}
    for way in WAYS:
        wave = waves[way]
        if isinstance(wave, str):
            verdicts[way] = ("off" if wave.startswith("OFF") else "both have none" if isinstance(loop, str) else "NONE", wave)
            continue
        if isinstance(loop, str):
            verdicts[way] = ("has one", f"the loop: {loop}")
            continue
        far = apart(loop, wave, end)
        if far <= 2e-3 * (1 + 0.5 * max(abs(value) for row in loop for value in row[1:])):
            verdicts[way] = ("alike", f"{far:.1e}")
            continue
        careful = careful or run(folder, seed, "careful")
        if isinstance(careful, str):
            verdicts[way] = ("NO TRUTH", f"{far:.1e}, {careful}")
            continue
        own, theirs = apart(careful, wave, end), apart(careful, loop, end)
        verdicts[way] = ("FAR" if own > 2 * theirs and own > theirs + 2e-3 else "loop far" if theirs > 2 * own and theirs > own + 2e-3 else "both near" if max(own, theirs) < 2e-2 else "BOTH FAR", f"{far:.1e} apart, {own:.1e} and the loop {theirs:.1e} from the careful run")
    return kind, verdicts, {way: len(wave) for way, wave in waves.items() if not isinstance(wave, str)}


def main():
    told = dict(a.split("=", 1) for a in sys.argv[4:] if "=" in a)
    first, count = int(told.get("first", 0)), int(told.get("count", 110))
    seeds = range(first, first + count) if "kind" not in told else [(first + k) * len(NAMES) + NAMES.index(told["kind"]) for k in range(count)]
    folder = pathlib.Path(sys.argv[3]).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    counts = collections.Counter()
    with ThreadPoolExecutor(4) as pool:
        for seed, (kind, verdicts, points) in zip(seeds, pool.map(lambda seed: judge(folder, seed), seeds)):
            counts.update((way, verdict) for way, (verdict, _) in verdicts.items())
            if "show" in sys.argv or any(verdict.isupper() for verdict, _ in verdicts.values()):
                print(f"{seed} {kind}, points {points}: " + "; ".join(f"{way} {verdict}, {why}" for way, (verdict, why) in verdicts.items()), flush=True)
    for (way, verdict), number in sorted(counts.items()):
        print(f"{way}: {number} {verdict}")
    return any(verdict in ("FAR", "NONE") for _, verdict in counts)


if __name__ == "__main__":
    OURS, DRIVER = sys.argv[1:3]
    WAYS = ("window", "card") if DRIVER != "-" else ("card",)
    sys.exit(main())
