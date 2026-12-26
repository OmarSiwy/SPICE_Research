"""Operating points of linear circuits in which some nodes are held by capacitors alone: a thousand drawn, the truth by arithmetic.
OURS=<circuit-spice> [BEFORE=<circuit-spice of main>] islands.py [how many, 1500] [wires]     under a minute; NG=<ngspice 47> may stand beside them, but takes half a minute
for each node held by capacitors alone, and finds none
The circuits: up to eight nodes on resistors of 1 micro-ohm to 1 gigaohm, fed by sources of volts and amperes; capacitors of 1 fF to 1 mF at them, straight or behind a resistor of their own, so
that some nodes take from picoseconds to weeks to move; and in most of them one to three islands, nodes or pairs of nodes joined by a resistor, that hang on capacitors alone.
The truth: at rest no current flows through a capacitor, so the resistors alone give all volts but the islands'; an island keeps the charge it has with everything at 0 V, which is none. Both by
exact fractions; a circuit whose volts a double cannot carry, a gigaohm behind a micro-ohm, is not judged. `.op` must give it, and a `.tran` behind it, in which nothing moves, must stay there.
Every fourth circuit has a current of 0 or 2 a beside a load that brings a: no point, and `.op` must say so.
On main 84460370 4 V through 10 megohm onto 1 uF with 1 ohm in series stood at 4e-7 V as soon as such a node was in the circuit, exit 0 and no word: the first steps of the run that settles in
time are 10 ns, a slow node moves by under a microvolt in them, and that counted as rest.
26 December 2026, 1,500 draws, 469 of them not judged: without such a node main has 145 of 145 right; with one 65 of 628 wrong and 22 not found; and of 258 circuits without a point 107 are told one.
With `wires` every island is a wire of three or four nodes on resistors up to six decades apart, whose last pivot is a rounding of the largest: until 26 December 2026 one in some 7,000 passed for
sound and stood at 0 V without a word (DECISIONS K26), so ask for 20,000.
Exit 1: a wrong point, a run that leaves it, a point for a circuit that has none, or no point where BEFORE has the right one."""
import collections, csv, os, random, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from fractions import Fraction


def solved(size, rows, right):
    """The solution of a full system of fractions, or nothing where it is singular."""
    rows = [row[:] + [value] for row, value in zip(rows, right)]
    for at in range(size):
        pivot = next((k for k in range(at, size) if rows[k][at] != 0), None)
        if pivot is None:
            return None
        rows[at], rows[pivot] = rows[pivot], rows[at]
        for k in range(size):
            if k != at and rows[k][at] != 0:
                share = rows[k][at] / rows[at][at]
                rows[k] = [a - share * b for a, b in zip(rows[k], rows[at])]
    return [rows[at][size] / rows[at][at] for at in range(size)]


def draw(seed, wires=False):
    """The cards, the volts by node or nothing where there is no point, how many islands, and whether a double has the digits for it."""
    r = random.Random(f"islands {seed}")
    value = lambda low, high: float(f"{10 ** r.uniform(low, high):.3g}")
    count = r.randint(2, 8)
    fixed = {"s": float(f"{r.uniform(-20, 20):.4g}"), "0": 0.0}
    resistors, amperes, capacitors = [], [], []
    for k in range(count):  # every node has a way to one before it, so all have one to ground or the source
        resistors.append((f"n{k}", r.choice(["s", "s", "0"] if k == 0 else [f"n{r.randrange(k)}", f"n{r.randrange(k)}", "s"]), value(*r.choice(((-6, -2), (0, 5), (5, 9), (5, 9))))))
    for _ in range(r.randint(0, 3)):
        a, b = r.choice([f"n{k}" for k in range(count)]), r.choice(["0", "s", *(f"n{k}" for k in range(count))])
        if a != b:
            resistors.append((a, b, value(-3, 9)))
    if r.random() < 0.4:
        amperes.append((f"n{r.randrange(count)}", value(-12, -7)))
    for k in range(count):
        if r.random() < 0.7:
            if r.random() < 0.6:
                resistors.append((f"n{k}", f"e{k}", value(-6, 2)))
            capacitors.append((f"e{k}" if resistors[-1][:2] == (f"n{k}", f"e{k}") else f"n{k}", "0", value(-15, -3)))
    islands, groups = r.choice((0, 1, 1, 1, 2, 3)), []
    for k in range(islands):
        if wires:
            members, lowest = [f"{letter}{k}" for letter in "ijkl"[:r.randint(3, 4)]], r.uniform(-3, 0)
            resistors += [(members[at], members[r.randrange(at)], value(lowest, lowest + 6)) for at in range(1, len(members))]
        else:
            members = [f"i{k}"] + ([f"j{k}"] if r.random() < 0.3 else [])
            if len(members) > 1:
                resistors.append((members[0], members[1], value(-3, 9)))
        groups.append(members)
        for end in range(r.randint(2, 3)):
            others = ["0", "s", *(f"n{q}" for q in range(count)), *(f"i{q}" for q in range(k))]
            capacitors.append((r.choice(members) if end else members[0], ["0", r.choice(others[1:])][end] if end < 2 else r.choice(others), value(-15, -8)))
    names = sorted({node for one in resistors + capacitors for node in one[:2]} - set(fixed))
    place = {name: at for at, name in enumerate(names)}
    exact = lambda x: Fraction(repr(x))
    rows, right = [[Fraction(0)] * len(names) for _ in names], [Fraction(0)] * len(names)

    def stamp(a, b, weight):
        for one, other in ((a, b), (b, a)):
            if one in place:
                rows[place[one]][place[one]] += weight
                if other in place:
                    rows[place[one]][place[other]] -= weight
                else:
                    right[place[one]] += weight * exact(fixed[other])
    for a, b, ohms in resistors:
        stamp(a, b, 1 / exact(ohms))
    for node, amps in amperes:
        right[place[node]] += exact(amps)
    for members in groups:  # the sum of its rows says 0 = 0: in place of one of them, that its charge is none
        at = place[members[0]]
        rows[at], right[at] = [Fraction(0)] * len(names), Fraction(0)
        for a, b, farads in capacitors:
            for one, other in ((a, b), (b, a)):
                if one in members and other not in members:
                    rows[at][place[one]] += exact(farads)
                    if other in place:
                        rows[at][place[other]] -= exact(farads)
                    else:
                        right[at] += exact(farads) * exact(fixed[other])
    volts = solved(len(names), rows, right)
    # What the last digits of a double may leave: every row is a conductance's or a capacitance's, so its inverse has no negative entry, and the roundings of all rows at their worst are one solve.
    rounding = [Fraction(8, 2**52) * sum((abs(weight * volt) for weight, volt in zip(row, volts)), abs(known)) for row, known in zip(rows, right)]
    lost = any(float(most) > 0.2 * (1e-3 * abs(float(volt)) + 1e-5) for most, volt in zip(solved(len(names), rows, rounding), volts))
    cards = f"vs s 0 {fixed['s']!r}\n" + "".join(f"r{k} {a} {b} {ohms!r}\n" for k, (a, b, ohms) in enumerate(resistors)) + "".join(f"i{k} 0 {node} {amps!r}\n" for k, (node, amps) in enumerate(amperes))
    cards += "".join(f"c{k} {a} {b} {farads!r}\n" for k, (a, b, farads) in enumerate(capacitors))
    if seed % 4 == 3:
        level, amps = float(f"{r.uniform(0.5, 5):.3g}"), value(-8, -3)
        cards += f"vg g 0 {2 * level!r}\nrg g h {level / amps!r}\nrh h k {value(-6, 1)!r}\nbg k 0 i=v(h)>{level!r}?{2 * amps!r}:0\ncg h 0 {value(-15, -6)!r}\n"
        volts = None
    return cards, None if volts is None else {name: float(volt) for name, volt in zip(names, volts)}, islands, lost


def run(program, cards, card, is_ngspice):
    """The points by node, or nothing where the program finds no point or gives up."""
    with tempfile.TemporaryDirectory() as folder:
        with open(os.path.join(folder, "deck.cir"), "w") as file:
            file.write("islands\n" + cards + (f".options klu\n.control\nset numdgt=12\n{card[1:]}\nset wr_singlescale\nwrdata out.data all\nprint all\nquit\n.endc\n.end\n" if is_ngspice else f"{card}\n.end\n"))
        try:
            done = subprocess.run([program, *(["-b", "deck.cir"] if is_ngspice else ["deck.cir", "out=out.data", "threads=1"])], cwd=folder, capture_output=True, text=True, timeout=30)
        except subprocess.TimeoutExpired:
            return None
        said, out = done.stdout + done.stderr, os.path.join(folder, "out.data")
        if is_ngspice:
            found = {name: [float(volt)] for name, volt in re.findall(r"(?m)^(\w+) = (\S+)$", said)}
            return found if found and "aborted" not in said else None
        if done.returncode or not os.path.exists(out):
            return None
        rows = list(csv.reader(open(out)))
        return {name[2:-1]: [float(row[k]) for row in rows[1:]] for k, name in enumerate(rows[0]) if name.startswith("v(") and "#" not in name}


def furthest(found, volts):
    """Of all nodes and points the furthest off its truth, in units of a thousandth of its volts and 10 uV; the node, and what it was told."""
    return max(((abs(point - volts[node]) / (1e-3 * abs(volts[node]) + 1e-5), node, point) for node, points in found.items() if node in volts for point in points), default=(0, "", 0))


def main():
    programs = {who: os.environ[who] for who in ("OURS", "BEFORE", "NG") if who in os.environ}
    seeds, wires = range(int(sys.argv[1]) if len(sys.argv) > 1 else 1500), "wires" in sys.argv

    def ask(seed):
        cards, volts, islands, lost = draw(seed, wires)
        if lost:
            return seed, cards, volts, islands, None
        end = 10 ** random.Random(seed).uniform(-9, 1)
        said = {}
        for who, program in programs.items():
            point = run(program, cards, ".op", who == "NG")
            if volts is None:
                said[who] = ("refused" if point is None else "TOLD", "", 0)
                continue
            if point is None:
                said[who] = ("no point", "", 0)
                continue
            off, node, told = furthest(point, volts)
            if off > 1:
                said[who] = ("WRONG", node, told)
                continue
            moved = run(program, cards, f".tran {end / 50:.3g} {end:.3g}", False) if who != "NG" else point
            if moved is None:
                said[who] = ("right, but its run gives up", "", 0)
                continue
            off, node, told = furthest(moved, volts)
            said[who] = ("LEAVES IT", node, told) if off > 3 else ("right", "", 0)
        return seed, cards, volts, islands, said
    faults, table = 0, collections.defaultdict(collections.Counter)
    with ThreadPoolExecutor(5) as pool:
        for seed, cards, volts, islands, said in pool.map(ask, seeds):
            if said is None:
                table["not judged", ""]["for want of digits"] += 1
                continue
            kind = "no point" if volts is None else f"{min(islands, 1) and 'islands' or 'no island'}"
            for who, (what, *_) in said.items():
                table[kind, who][what] += 1
            ours, before = said["OURS"][0], said.get("BEFORE", ("-",))[0]
            if ours in ("WRONG", "LEAVES IT", "TOLD") or ours != "right" == before:
                faults += 1
                if faults <= 20:
                    node = said["OURS"][1]
                    print(f"FAULT {seed}, {islands} islands: " + ", ".join(f"{who} {what}" + (f" v({at}) {volt:.5g}" if at else "") for who, (what, at, volt) in said.items()) + (f"; right {volts[node]:.5g}" if node else ""))
    for (kind, who), counts in sorted(table.items()):
        print(f"{kind:10} {who:7} " + ", ".join(f"{number} {what}" for what, number in counts.most_common()))
    print(f"{faults} faults in {len(seeds)} circuits")
    return faults > 0


if __name__ == "__main__":
    sys.exit(main())
