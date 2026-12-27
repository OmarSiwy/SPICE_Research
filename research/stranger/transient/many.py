"""Many floating gates at once: up to a thousand transistors whose gates hang on leaks of 1e10 to 1e15 ohm or on capacitors alone, each for itself, coupled in pairs, in one row, or each on the drain of the one before; the leaks also with 1 to 100 ohm
between the wire and its gate (`behind`), and the capacitors also with a leak of 1e10 to 1e15 ohm that joins two wires, or the whole row, and holds none (`joined`). Is the point right, and what does it cost?
OURS=<circuit-spice> [BEFORE=<circuit-spice>] [NG=<ngspice 47>] many.py [draws of each, 4] [gates, 10,100,1000]     through busy.sh; LIMIT seconds a run, 60
The truth needs no program: a gate of level 1 without an oxide draws no current and holds no charge, so the gates' volts are a tridiagonal system, solved here in 60 digits, and each drain's volt is the root of a square.
A gate on capacitors alone has the charge that it has at 0 V, none, so capacitors divide as conductances do. The control is the same circuit with every leak a million times stronger and every capacitor a resistor in its proportion:
the same truth to the last digit that is judged, with nothing in it that floats. It must be right in every program, or the judge is wrong; and the time over its time is what the floating costs.
Wrong is a volt off by a thousandth of itself and 10 uV. Exit 1: a wrong volt, no point, or a control that is not right."""
import collections, csv, os, random, re, subprocess, sys, tempfile, time
from decimal import Decimal, getcontext

getcontext().prec = 60
PROGRAMS = {who: os.environ[who] for who in ("OURS", "BEFORE", "NG") if who in os.environ}
LIMIT = float(os.environ.get("LIMIT", "60"))
SUPPLY, THRESHOLD, GAIN = 1.8, 0.5, 100e-6


def drain(gate, load, width):
    """The volts of a drain on a load from the supply: the square law, no channel length modulation."""
    over, slope = gate - THRESHOLD, load * GAIN * width
    if over <= 0:
        return SUPPLY
    volt = SUPPLY - slope * over * over / 2
    if volt >= over:
        return volt
    b = 1 + slope * over
    return 2 * SUPPLY / (b + (b * b - 2 * slope * SUPPLY) ** 0.5)


def draw(kind, coupling, gates, seed, held):
    """The cards and the volts of every gate and drain; `held` gives the control."""
    r = random.Random(f"many {kind} {coupling} {gates} {seed}")
    kind, how = (kind.split() + [""])[:2]
    # A weight is a leak's conductance or a capacitance, both in 1e-10 S and in farads; the control has it as a conductance, 1e6 times the leak's.
    weight = (lambda: float(f"{10 ** r.uniform(-15, -10):.3g}")) if kind == "leaks" else (lambda: float(f"{10 ** r.uniform(-15, -12):.3g}"))
    count, cards = [0], [f"vdd d 0 {SUPPLY}", "vs s 0 1.1", ".model n nmos level=1 vto=0.5 kp=100u is=1e-16"]

    def part(a, b, size):
        count[0] += 1
        ohms = 1 / (size * (1e6 if kind == "leaks" else 1e9)) if held else 1 / size
        cards.append(f"c{count[0]} {a} {b} {size!r}" if kind == "capacitors" and not held else f"r{count[0]} {a} {b} {ohms!r}")

    loads, widths = [float(f"{10 ** r.uniform(3, 5):.3g}") for _ in range(gates)], [float(f"{r.uniform(1, 20):.3g}") for _ in range(gates)]
    volts, near, own, known = {}, [Decimal(0)] * (gates + 1), [Decimal(0)] * gates, [Decimal(0)] * gates
    for k in range(gates):
        above, below = weight(), weight()
        if coupling == "stages" and k:  # from the drain before: known when its turn comes, for a gate loads it by next to nothing
            if held:  # what holds it would load the drain, so a follower stands between
                cards.append(f"e{k} x{k} 0 o{k - 1} 0 1")
            part(f"x{k}" if held else f"o{k - 1}", f"g{k}", above)
            part(f"g{k}", "0", below)
            volts[f"g{k}"] = volts[f"o{k - 1}"] * above / (above + below)
        else:
            source = r.choice(("d", "s"))
            # In pairs and in the row some gates have no way of their own: what holds them is the next one.
            alone = coupling in ("alone", "stages") or how == "joined" or k % 2 == 0 or r.random() < 0.3
            if alone:
                part(source, f"g{k}", above)
                part(f"g{k}", "0", below)
                own[k] += Decimal(above) + Decimal(below)
                known[k] += Decimal(above) * Decimal({"d": SUPPLY, "s": 1.1}[source])
            if k and (coupling == "row" or coupling == "pairs" and k % 2):
                size = weight()
                if how == "joined":  # one island: next to no volts between them, whatever joins them
                    cards.append(f"rj{k} g{k - 1} g{k} {1e-5 if held else 10 ** r.uniform(10, 15):.3g}")
                    near[k] = Decimal(1)
                else:
                    part(f"g{k - 1}", f"g{k}", size)
                    near[k] = Decimal(size)
            volts[f"g{k}"] = float(known[k] / own[k]) if coupling == "stages" else None
        if coupling == "stages":
            volts[f"o{k}"] = drain(volts[f"g{k}"], loads[k], widths[k])
        gate = f"p{k}" if how == "behind" else f"g{k}"
        cards += [f"rl{k} d o{k} {loads[k]!r}", f"m{k} o{k} {gate} 0 0 n w={widths[k]!r}u l=1u"] + ([f"rp{k} g{k} p{k} {10 ** r.uniform(0, 2):.3g}"] if how == "behind" else [])
    if coupling != "stages":
        diagonal, right = [own[k] + near[k] + near[k + 1] for k in range(gates)], known[:]
        for k in range(1, gates):
            share = near[k] / diagonal[k - 1]
            diagonal[k] -= share * near[k]
            right[k] += share * right[k - 1]
        after = Decimal(0)
        for k in reversed(range(gates)):
            after = (right[k] + near[k + 1] * after) / diagonal[k]
            volts[f"g{k}"], volts[f"o{k}"] = float(after), drain(float(after), loads[k], widths[k])
    return "\n".join(cards) + "\n", volts


def run(who, cards):
    """Seconds, the volts by node or nothing, and what was said."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        with open(folder + "/deck.cir", "w") as file:
            file.write("many\n" + cards + (".control\nset numdgt=12\nop\nprint all\nquit\n.endc\n.end\n" if who == "NG" else ".op\n.end\n"))
        began = time.monotonic()
        try:
            done = subprocess.run([PROGRAMS[who], *(["-b", "deck.cir"] if who == "NG" else ["deck.cir", "out=out.csv", "threads=1"])], cwd=folder, capture_output=True, text=True, timeout=LIMIT)
        except subprocess.TimeoutExpired:
            return LIMIT, None, "no end"
        took, said = time.monotonic() - began, done.stdout + done.stderr
        if who == "NG":
            found = {name: float(volt) for name, volt in re.findall(r"(?m)^(\w+) = (\S+)$", said)}
            return took, found if found and "aborted" not in said else None, said
        if done.returncode or not os.path.exists(folder + "/out.csv"):
            return took, None, said
        names, row = list(csv.reader(open(folder + "/out.csv")))[:2]
        return took, {name[2:-1]: float(volt) for name, volt in zip(names, row) if name.startswith("v(")}, said


def furthest(found, volts):
    return max((abs(found.get(node, float("inf")) - volt) / (1e-3 * abs(volt) + 1e-5), node) for node, volt in volts.items())


def main():
    draws = int(sys.argv[1]) if len(sys.argv) > 1 else 4
    sizes = [int(word) for word in sys.argv[2].split(",")] if len(sys.argv) > 2 else [10, 100, 1000]
    faults = 0
    for kind in ("leaks", "leaks behind", "capacitors", "capacitors joined"):
        for coupling in ("pairs", "row") if "joined" in kind else ("alone", "pairs", "row", "stages"):
            for gates in sizes:
                count, times, first = {who: collections.Counter() for who in PROGRAMS}, collections.defaultdict(list), {}
                for seed in range(draws):
                    for held in (True, False):
                        cards, volts = draw(kind, coupling, gates, seed, held)
                        for who in PROGRAMS:
                            took, found, said = run(who, cards)
                            times[who, held].append(took)
                            off, node = furthest(found, volts) if found else (0, "")
                            verdict = "right" if found and off <= 1 else "WRONG" if found else "none"
                            warned = " told" if verdict == "WRONG" and "warning" in said.lower() else ""
                            count[who][("control " if held else "") + verdict + warned] += 1
                            faults += verdict != "right" and (held or who == "OURS")
                            if verdict != "right" and (who, held) not in first:
                                first[who, held] = f"seed {seed}{' control' if held else ''}: " + (f"v({node}) = {found.get(node)} for {volts[node]:.6g}" if found else next((line for line in said.split("\n") if re.search("refused|COMPLETE|rror|no end", line)), said[-100:]))[:170]
                middle = lambda who, held: sorted(times[who, held])[len(times[who, held]) // 2]
                print(f"{kind}, {coupling}, {gates}: " + "; ".join(f"{who} {dict(count[who])} {middle(who, False):.3f} s, held {middle(who, True):.3f}" for who in PROGRAMS), flush=True)
                for (who, _), words in first.items():
                    print(f"   {who} {words}", flush=True)
    print(f"{faults} faults")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
