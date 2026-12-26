"""Operating points of circuits with transistors, diodes and switches in which some nodes are held by capacitors alone: drawn ones, the truth by a slow rise in two programs.
OURS=<circuit-spice> BEFORE=<circuit-spice of main> NG=<ngspice 47> floating.py [how many, 850] [a word of the kind]     two minutes at five at once; the word `asked` asks the cards alone, 1,500 draws in one

islands.py beside it draws linear circuits, where fractions are the truth. Here a gate, a base or a diode feels the volts, so there is no arithmetic for it.
The truth: an island keeps the charge it has with everything at 0 V. So `.op` must stand where a run ends in which all sources rise slowly from nothing and then hold, thirty of the circuit's slowest time constants
long and twice that behind them. ngspice and BEFORE both make that run and must agree to 0.3%, or the circuit is not judged. Behind the point a `.tran` in which nothing moves must stay there.
Levels 1, 2, 3, 6 and 9 have Meyer's capacitances, whose charge depends on the way there: ngspice itself puts one gate at 0.470 or 0.481 V by how fast the supply rises. For these the span of quick and slow rises counts.
A flip-flop has two states and a third between them: any that its own run keeps is right. A current into an island has no point and must be refused.
`asked`: what a deck may ask of such a node, .nodeset, .ic, .step over a capacitor inside, .dc, .temp, a pulse there and back, ic= under uic; by a divider of capacitors by hand, and with a gate
by the program's own single `.op`.

26 December 2026, 850 draws. Main 4a8c04c9: 44 wrong, diodes between capacitors 19 and transistors that are off 20 of them; 662 right. The islands' program 9ab45f1f: 706 right, 3 wrong. Both refuse the 53 without a point; of 55 the
two rises do not agree, and these are not judged. What is left on both: 33 not found, loud, where two currents into a gate's island cancel, or one is nothing at all, `dc 0 ac 1` at a charge amplifier's input too; and 3 a few percent off on
Meyer's levels, for the run that settles takes long steps: a slow driver's gate stands at 0.952 V, and at 1.040 in fine steps as in ngspice. `asked`: 1,500 draws, all right on both.
Exit 1: a wrong point, a run that leaves it, a point where there is none, or none where BEFORE has the right one."""
import collections, csv, os, random, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

PROGRAMS = {who: os.environ.get(who, "") for who in ("OURS", "BEFORE", "NG")}
MEYER = "tox=8n cgso=0.2n cgdo=0.2n"
LEVELS = {
    "1": "level=1 vto={v} kp={k} lambda=0.02 " + MEYER,
    "2": "level=2 vto={v} kp={k} nsub=1e17 " + MEYER,
    "3": "level=3 vto={v} kp={k} theta=0.1 " + MEYER,
    "6": "level=6 vto={v} kc={k} " + MEYER,
    "9": "level=9 vto={v} kp={k} " + MEYER,
    "BSIM3": "level=8 version=3.3.0 tox=8n vth0={v}",
    "BSIM4": "level=14 version=4.8.2 toxe=4n vth0={v}",
}
DIODE = ".model dd d is=1e-14 cjo=0.05p\n"


class Draw:
    """What the kinds draw from: numbers as a card has them, and the parts that many of them share. `{2.5}` in a card is the height of a source that rises."""

    def __init__(self, seed):
        self.r = random.Random(f"floating {seed}")
        self.level = self.r.choice(sorted(LEVELS))
        self.volts = round(self.r.uniform(1, 3.3), 2)
        self.wide = f"w={self.r.uniform(1, 20):.3g}u l={self.r.choice(('0.5u', '1u', '5u'))}"
        self.load = self.of(3, 6)
        card = LEVELS[self.level].format
        self.top = f".model n nmos {card(v='0.5', k='100u')}\n.model p pmos {card(v='-0.5', k='40u')}\nvdd d 0 {{{self.volts}}}\n"

    def of(self, low, high):
        return f"{10 ** self.r.uniform(low, high):.3g}"

    def farads(self):
        return self.of(-14.5, -12)

    def divider(self, above, node):
        return f"ca{node} {above} {node} {self.farads()}\ncb{node} {node} 0 {self.farads()}\n"

    def stage(self, gate, drain="o", name="1", source="0"):
        return f"rl{name} d {drain} {self.load}\nm{name} {drain} {gate} {source} 0 n {self.wide}\n"


# Each kind: the cards, the nodes that are read, and the seconds of its slowest time constant; None for these where it has no point.
def divider(d):
    return d.top + d.divider("d", "g") + d.stage("g"), "g o", 1e-6


def slow_driver(d):
    ohms, farads = d.of(5, 8), d.of(-9, -6)
    return d.top + f"rs d s {ohms}\ncs s 0 {farads}\n" + d.divider("s", "g") + d.stage("g"), "s g o", float(ohms) * float(farads)


def two_in_a_row(d):
    return d.top + d.divider("d", "g") + d.stage("g") + d.divider("o", "h") + d.stage("h", "q", "2"), "g o h q", 1e-6


def coupled(d):
    return d.top + d.divider("d", "g") + f"cc g h {d.farads()}\nch h 0 {d.farads()}\n" + d.stage("g"), "g h o", 1e-6


def inverter(d):
    return d.top + d.divider("d", "g") + f"m1 o g 0 0 n {d.wide}\nm2 o g d d p {d.wide}\nro o 0 1e9\n", "g o", 1e-6


def gain_of_one(d):
    return d.top + d.divider("d", "g") + "e1 e 0 g 0 1\n" + d.divider("e", "h") + d.stage("h"), "g h o", 1e-6


def diode_between(d):
    return f".options gmin=1e-20\n.model dd d is=1e-15 cjo=0.1p\nvdd d 0 {{{d.volts}}}\nca d x {d.farads()}\nd1 x y dd\ncb y 0 {d.farads()}\n", "x y", 40.0


def cancelling(d):
    amperes = d.of(-9, -5)
    return d.top + d.divider("d", "g") + f"i1 0 g {amperes}\ni2 g 0 {amperes}\n" + d.stage("g"), "g o", 1e-6


def fed(d):
    return d.top + d.divider("d", "g") + f"i1 0 g {d.of(-9, -5)}\n" + d.stage("g"), "g o", None


def base(d):
    return (".model q npn is=1e-16 bf=100 cje=0.1p cjc=0.05p\n" + f"vdd d 0 {{{d.volts}}}\nrb d b {d.of(5, 6)}\nq1 k b 0 q\nrk d k {d.of(3, 4)}\nca k x {d.farads()}\ncb x 0 {d.farads()}\n", "b k x", 1e-6)


def flip_flop(d):
    pairs = "".join(f"mp{k} {out} {into} d d p {d.wide}\nmn{k} {out} {into} 0 0 n {d.wide}\n" for k, out, into in ((1, "a", "b"), (2, "b", "a")))
    return d.top + pairs + f"ra a 0 {d.of(4, 5)}\n" + d.divider("a", "x"), "a b x", 1e-6


def stack(d):
    return d.top + d.divider("d", "g") + d.divider("d", "h") + d.stage("g", source="s") + f"m2 s h 0 0 n {d.wide}\n", "g h s o", 3.0


def bootstrap(d):
    return DIODE + d.top + f"d1 d b dd\ncb b s {d.farads()}\nrs s 0 {d.of(3, 5)}\n" + d.stage("b", source="s"), "b s o", 4.0


def sampled(d):
    return ".model sw sw vt=1 vh=0.1 ron=1k roff=1e12\n" + d.top + f"s1 d x k 0 sw\nvk k 0 0\nch x 0 {d.farads()}\n" + d.divider("x", "y") + d.stage("x"), "x y o", 4.0


def pump(d):
    return (DIODE + f"vdd d 0 {{{d.volts}}}\nvl l 0 {{{d.volts}}}\nd1 d a dd\nca a 0 {d.farads()}\nd2 a b dd\ncb b l {d.farads()}\nd3 b o dd\nco o 0 {d.farads()}\nro o 0 {d.of(5, 8)}\n" + d.divider("o", "x"), "a b o x", 4.0)


def pass_transistor(d):
    return d.top + f"mp d k x 0 n {d.wide}\nvk k 0 0\nch x 0 {d.farads()}\n" + d.divider("x", "y") + d.stage("x") + d.stage("y", "q", "2"), "x y o q", 8.0


KINDS = (divider, slow_driver, two_in_a_row, coupled, inverter, gain_of_one, diode_between, cancelling, fed, base, flip_flop, stack, bootstrap, sampled, pump, pass_transistor)


def run(who, cards, card, nodes):
    """The last row of a run, or of a point, by node; nothing where the program finds none or gives up."""
    names, is_ngspice = [f"v({node})" for node in nodes], who == "NG"
    with tempfile.TemporaryDirectory() as folder:
        out = os.path.join(folder, "out.data")
        with open(os.path.join(folder, "deck.cir"), "w") as file:
            file.write("floating\n" + cards + (f".options klu\n.control\n{card[1:]}\nset wr_singlescale\nwrdata out.data {' '.join(names)}\nquit\n.endc\n.end\n" if is_ngspice else f"{card}\n.end\n"))
        try:
            done = subprocess.run([PROGRAMS[who], *(["-b", "deck.cir"] if is_ngspice else ["deck.cir", "out=out.data", "threads=1"])], cwd=folder, capture_output=True, text=True, timeout=30)
        except subprocess.TimeoutExpired:
            return None
        if not os.path.exists(out) or (done.returncode and not is_ngspice) or "aborted" in done.stdout + done.stderr:
            return None
        if is_ngspice:
            rows = [line.split() for line in open(out)]
            return [float(volt) for volt in rows[-1][1:]] if rows else None
        head, *rows = list(csv.reader(open(out))) or [[]]
        return [float(rows[-1][head.index(name)]) for name in names] if rows else None


def risen(who, cards, nodes, slow, rise):
    """Where the circuit stands long after its sources rose from nothing in `rise` seconds."""
    end = 30 * slow
    return run(who, re.sub(r"\{([\d.]+)\}", lambda volts: f"pwl(0 0 {rise:g} {volts[1]})", cards) + f".ic v({nodes[0]})=0\n", f".tran {end / 200:g} {3 * end:g} 0 {end / 200:g} uic", nodes)


def near(one, other, times=1):
    return one is not None and other is not None and all(abs(a - b) < times * (3e-3 * max(abs(a), abs(b)) + 2e-3) for a, b in zip(one, other))


def judged(seed, word):
    kinds = [kind for kind in KINDS if word in kind.__name__]
    kind, d = kinds[seed % len(kinds)], Draw(seed)
    cards, nodes, slow = kind(d)
    nodes, still = nodes.split(), re.sub(r"\{([\d.]+)\}", r"\1", cards)
    found = {who: run(who, still, ".op", nodes) for who in ("OURS", "BEFORE")}
    if slow is None:
        return kind, cards, {who: "refused" if volts is None else "TOLD" for who, volts in found.items()}, found, None
    truth, second = (risen(who, cards, nodes, slow, 30 * slow) for who in ("NG", "BEFORE"))
    if not near(truth, second):
        return kind, cards, None, found, truth
    spans = None

    def verdict(who):
        nonlocal spans
        volts = found[who]
        if volts is None:
            return "not found"
        behind = run(who, still, f".tran {slow / 3:g} {30 * slow:g}", nodes)
        if not near(volts, truth, 3):
            if kind is flip_flop and near(behind, volts, 3):
                return "right"
            if d.level.startswith("BSIM") or "nmos" not in cards:
                return "WRONG"
            spans = spans or list(zip(truth, second, *filter(None, (risen(one, cards, nodes, slow, rise) for rise in (1e-12, 0.03 * slow) for one in ("NG", "BEFORE")))))
            if any(not min(span) - 0.5 * (max(span) - min(span)) - 5e-3 * (1 + abs(min(span))) <= volt <= max(span) + 0.5 * (max(span) - min(span)) + 5e-3 * (1 + abs(max(span))) for volt, span in zip(volts, spans)):
                return "WRONG"
        return "right" if near(behind, volts, 3) else "LEAVES IT"
    return kind, cards, {who: verdict(who) for who in found}, found, truth


def asked(seed):
    """Every question of one draw: (question, who, verdict, what was found)."""
    r = random.Random(f"asked {seed}")
    of = lambda low, high: float(f"{10 ** r.uniform(low, high):.3g}")
    has_gate, volts = seed % 2 == 1, round(r.uniform(0.5, 5), 2) * r.choice((1, -1))
    volts, above, other, below, ohms, far, start = abs(volts) if has_gate else volts, of(-15, -9), of(-15, -9), of(-15, -9), of(0, 7), of(-13, -9), round(r.uniform(-4, 4), 2)
    gate = f".model n nmos {LEVELS[r.choice(('BSIM3', 'BSIM4'))].format(v='0.5')}\nrl p o 10k\nm1 o g 0 0 n w=5u l=1u\n" if has_gate else ""
    end = max(20 * ohms * (above + far), 1e-9)
    still, by_hand = f".tran {end / 50:g} {end:g}\n", volts * above / (above + below)

    def cards(source=volts, farads=above):
        return f"asked\nvdd p 0 {source}\nrs p d {ohms}\ncd d 0 {far}\nca d g {farads}\ncb g 0 {below}\n{gate}"

    def every(who, text):
        """v(g) of every row of every table that the deck writes, in order."""
        with tempfile.TemporaryDirectory() as folder:
            open(os.path.join(folder, "deck.cir"), "w").write(text + ".end\n")
            done = subprocess.run([PROGRAMS[who], "deck.cir", "out=out.data", "threads=1"], cwd=folder, capture_output=True, text=True, timeout=60)
            tables = [list(csv.reader(open(os.path.join(folder, name)))) for name in sorted(os.listdir(folder)) if name.startswith("out.data")]
            return [] if done.returncode else [float(row[table[0].index("v(g)")]) for table in tables for row in table[1:]]
    said = []
    for who in ("OURS", "BEFORE"):
        single = lambda **other: (every(who, cards(**other) + ".op\n") or [float("nan")])[0]
        same = lambda found, want, share=2e-3: len(found) == len(want) and all(abs(a - b) <= share * abs(b) + 1e-5 * abs(volts) + 1e-6 for a, b in zip(found, want))
        point, sweep = single(), [volts * k / 4 for k in range(5)]
        ask = lambda question, text, want, share=2e-3, part=lambda found: found: said.append((question, who, "not found" if not (found := every(who, text)) else "right" if same(part(found), want, share) else "WRONG", f"{found[:3]} for {want}\n{text}"))
        ends = lambda found: [found[0], found[-1]]
        if not has_gate:
            ask(".op", cards() + ".op\n", [by_hand])
            pulse = lambda low, high, width: f"pulse({low} {high} {end:g} {end / 10:g} {end / 10:g} {width * end:g})"
            ask("a pulse of the source", cards(pulse(0, volts, 100)) + f".tran {end / 20:g} {40 * end:g}\n", [0, by_hand], 5e-3, ends)
            ask("a pulse there and back", cards(pulse(volts, 0, 10)) + f".tran {end / 20:g} {40 * end:g}\n", [by_hand, by_hand], 8e-3, ends)
            ask(".temp", cards() + ".temp 85\n.op\n", [by_hand])
            ask("ic= under uic", f"asked\nvdd d 0 {volts}\nca d g {above} ic=0\ncb g 0 {below} ic={volts}\n{still.strip()} uic\n", [volts, volts], 2e-3, ends)
        ask("a run from the point", cards() + still, [point, point], 2e-3, ends)
        for card, want in ((f".nodeset v(g)={start}\n", point), (f".nodeset v(d)={start}\n", point), (f".ic v(g)={start}\n", start)):
            ask(card.split("=")[0] + ", a run", cards() + card + still, [want, want], 5e-3, ends)
            ask(card.split("=")[0] + ", .op", cards() + card + ".op\n", [point])
        ask(".step over a capacitor", ".param c=1p\n".join(("asked\n", cards(farads="{c}").removeprefix("asked\n"))) + f".step param c list {above} {other}\n.op\n", [point, single(farads=other)])
        ask(".dc", cards() + f".dc vdd 0 {volts} {volts / 4}\n", [single(source=volt) for volt in sweep], 5e-3)
    return said


def main():
    word = sys.argv[2] if len(sys.argv) > 2 else ""
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 850
    faults, table = 0, collections.defaultdict(collections.Counter)

    def note(name, said, more):
        nonlocal faults
        for who, verdict in said.items():
            table[name, who][verdict] += 1
        if said["OURS"] in ("WRONG", "LEAVES IT", "TOLD") or (said["OURS"] == "not found" and said["BEFORE"] == "right"):
            is_old = said["BEFORE"] == said["OURS"]
            faults += not is_old
            print(f"{'as BEFORE' if is_old else 'FAULT'}, {name}: OURS {said['OURS']}, BEFORE {said['BEFORE']}; {more}", flush=True)
    with ThreadPoolExecutor(5) as pool:
        if word == "asked":
            for seed, said in enumerate(pool.map(asked, range(count))):
                for question in dict.fromkeys(one[0] for one in said):
                    mine = {who: (verdict, more) for asks, who, verdict, more in said if asks == question}
                    note(question, {who: verdict for who, (verdict, _) in mine.items()}, f"draw {seed}: {mine['OURS'][1]}")
        else:
            for seed, (kind, cards, said, found, truth) in enumerate(pool.map(lambda seed: judged(seed, word), range(count))):
                if said is None:
                    table[kind.__name__, "OURS"]["not judged"] += 1
                else:
                    note(kind.__name__, said, f"draw {seed}: {found['OURS']}, right {truth}\n{cards}")
    for (name, who), counted in sorted(table.items()):
        print(f"{name:26} {who:7} " + ", ".join(f"{number} {verdict}" for verdict, number in counted.most_common()))
    print(f"{faults} faults in {count} draws")
    return faults > 0


if __name__ == "__main__":
    sys.exit(main())
