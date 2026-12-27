"""Wires that nothing but shut devices and leaks hold: channels in stacks and pass gates, bases and emitters, gate junctions, transistors with a floating body, open switches, chains of shut diodes. Each wire is two to four nodes on links of a micro-ohm to 100 ohm.
OURS=<circuit-spice> BEFORE=<circuit-spice of main> NG=<ngspice 47> held_wires.py [draws, 600] [a word of the kind]     some minutes, through busy.sh
The truth: the same circuit with each wire as one node, no link in it, solved by ngspice and by BEFORE at reltol 1e-7 and abstol 1e-19; where the two are not within 1e-4 of each other the draw is not judged.
OURS then has the wires as nodes on links, at the default options, and is asked six ways:
- op: every volt within 3 reltol and 30 uV of the truth, and nothing said of it.
- ask: .nodeset on a wire's node, which chooses nothing here, for there is one point; the order of the elements turned round; and a .tran behind the point, in which nothing moves.
- dc: a sweep of the volt that shuts the devices, there and back. Every point is what a single .op says at that volt, so what held the wire at the last point must be gone where it is let go.
- step: the same volts by .step, as lanes.
- ac: .ac, .tf and .noise as in the circuit with whole wires; what held a wire while its level was sought must not be in them.
Exit 1: a wrong volt, a word where the volt is right, or no point where BEFORE has the right one."""
import collections, csv, os, random, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

OURS, BEFORE, NG = (os.environ[who] for who in ("OURS", "BEFORE", "NG"))
TIGHT = ".options reltol=1e-7 abstol=1e-19 vntol=1e-10 itl1=1000 itl2=1000\n"
MODELS = """.model n1 nmos level=1 vto=0.5 kp=100u lambda=0.02 is=1e-15
.model p1 pmos level=1 vto=-0.5 kp=40u lambda=0.02 is=1e-15
.model nb nmos level=14 version=4.8.2
.model pb pmos level=14 version=4.8.2
.model n3 nmos level=8 version=3.3.0
.model p3 pmos level=8 version=3.3.0
.model so nmos level=SOI
.model q npn is=1e-16 bf=100 br=2 ise=1e-15 ne=1.8
.model qp pnp is=1e-16 bf=50 br=2
.model jn njf vto=-1 beta=1e-4 is=1e-14
.model zn nmf level=1 vto=-1 beta=1e-3
.model dd d is=1e-15
.model db d is=1e-13 n=1.2
.model sw sw vt=1 vh=0 ron=100 roff=ROFF
"""


class Draw:
    def __init__(self, seed):
        self.r = random.Random(f"held {seed}")
        self.family = self.r.choice(("1", "b", "3"))
        self.volts = round(self.r.uniform(0.8, 3), 2)
        self.count = 0
        self.cards = []

    def put(self, letter, rest):
        self.count += 1
        self.cards.append(f"{letter}{self.count} {rest}")

    def ohms(self, low, high):
        return f"{10 ** self.r.uniform(low, high):.3g}"

    def mos(self, drain, gate, source, kind="n"):
        size = f"w={self.r.uniform(1, 10):.3g}u l={self.r.choice(('0.2u', '0.5u', '1u'))}"
        self.put("m", f"{drain} {gate} {source} {'d' if kind == 'p' else '0'} {kind}{self.family} {size}")

    def leak(self, wire, share=0.6):
        """Now and then a resistor, a shut diode or a current of femtoamperes at the wire."""
        r = self.r
        if r.random() < share:
            self.put("r", f"{wire} {r.choice(('d', '0', 'half'))} {self.ohms(9, 14)}")
        if r.random() < 0.25:
            self.put("d", r.choice((f"{wire} d", f"0 {wire}")) + " dd")
        if r.random() < 0.15:
            self.put("i", f"0 {wire} {10 ** r.uniform(-15, -12):.3g}")

    def read(self, wire, name):
        """A stage that feels the wire."""
        self.put("r", f"d o{name} {self.ohms(4, 6)}")
        self.mos(f"o{name}", wire, "0")


def stack(d):
    for k in range(d.r.randint(1, 3)):
        d.mos("d", "g", "{w}")
        d.mos("{w}", d.r.choice(("g", "0")), "0")
    d.leak("{w}", 0.3)


def pass_gates(d):
    for k in range(d.r.randint(1, 4)):
        d.put("v", f"s{k} 0 {d.r.uniform(0, d.volts):.3g}")
        d.mos(f"s{k}", "g", "{w}")
        if d.r.random() < 0.4:
            d.mos(f"s{k}", "gp", "{w}", "p")
    d.leak("{w}")
    d.read("{w}", "a")


def two_wires(d):
    d.put("v", f"s 0 {d.r.uniform(0.2, d.volts):.3g}")
    d.mos("s", "g", "{w}"), d.mos("{w}", "g", "{u}"), d.leak("{w}"), d.leak("{u}", 1)
    if d.r.random() < 0.5:
        d.put("r", f"{{w}} {{u}} {d.ohms(9, 13)}")
    d.read("{u}", "a")


def bipolars(d):
    d.put("q", "d g {w} q"), d.put("q", "{w} g 0 q")
    if d.r.random() < 0.5:
        d.put("q", "{w} gp d qp")
    d.leak("{w}", 0.5)


def base(d):
    d.put("r", f"d {{w}} {d.ohms(9, 12)}")
    for k in range(d.r.randint(1, 3)):
        d.put("r", f"d c{k} {d.ohms(4, 7)}"), d.put("q", f"c{k} {{w}} {d.r.choice(('0', '0', 'half'))} q")
    d.leak("{w}", 0.3)


def darlington(d):
    d.put("r", f"d {{w}} {d.ohms(9, 12)}"), d.put("r", f"d c {d.ohms(4, 6)}")
    d.put("q", "c {w} {u} q"), d.put("q", "c {u} 0 q"), d.leak("{u}", 0.5)


def gate_junctions(d):
    d.put("r", f"{d.r.choice(('half', '0'))} {{w}} {d.ohms(9, 12)}")
    for k in range(d.r.randint(1, 3)):
        d.put("r", f"d c{k} {d.ohms(3, 5)}"), d.put(*d.r.choice((("j", f"c{k} {{w}} 0 jn"), ("z", f"c{k} {{w}} 0 zn"))))
    d.leak("{w}", 0.3)


def floating_bodies(d):
    for k in range(d.r.randint(1, 2)):
        d.put("m", "d g {w} 0 so w=2u l=0.3u"), d.put("m", "{w} g 0 0 so w=2u l=0.3u")
    d.leak("{w}", 0.5)
    if d.r.random() < 0.5:
        d.put("r", f"d o {d.ohms(4, 5)}"), d.put("m", "o {w} 0 0 so w=2u l=0.3u")


def switches(d):
    d.put("s", "d {w} k 0 sw"), d.put("s", "{w} {u} k 0 sw"), d.put("s", "{u} 0 k 0 sw"), d.leak("{w}", 0.3), d.leak("{u}", 0.3)
    d.read("{u}", "a")


def diodes(d):
    d.put("d", "{w} d dd"), d.put("d", "{u} {w} db"), d.put("d", "0 {u} dd"), d.leak("{w}", 0.4), d.leak("{u}", 0.4)
    d.read("{w}", "a")


KINDS = (stack, pass_gates, two_wires, bipolars, base, darlington, gate_junctions, floating_bodies, switches, diodes)


def draw(seed):
    """The kind, the circuit with whole wires and with nodes on links, each with the volts that shut it as a parameter, the wires' nodes, and the volts to sweep."""
    d = Draw(seed)
    kind = KINDS[seed % len(KINDS)]
    kind(d)
    r = d.r
    shut = round(r.uniform(0, 0.25), 3)
    top = [f"vd d 0 {d.volts}", f"vh half 0 {d.volts / 2:.3g}", "vg g 0 dc {shut} ac 1", "vp gp 0 {" + f"{d.volts}-shut" + "}", "vk k 0 dc {shut}"]
    for wire in ("{w}", "{u}"):
        if any(wire in card for card in d.cards) and r.random() < 0.8:
            d.put("c", f"{wire} {r.choice(('0', 'd'))} {10 ** r.uniform(-15, -12):.3g}")
    models = MODELS.replace("ROFF", d.ohms(11, 15)).replace("SOI", r.choice(("10", "55", "56", "58")))
    used = {word for card in d.cards for word in card.split()}
    models = "\n".join(line for line in models.strip().split("\n") if line.split()[1] in used) + "\n"
    whole = "\n".join(top + [card.format(w="w", u="u") for card in d.cards]) + "\n" + models
    nodes, links, cards = {}, [], []
    for wire in "wu":
        nodes[wire] = [f"{wire}{k}" for k in range(r.randint(2, 4))]
        links += [f"rl{node} {nodes[wire][r.randrange(k)]} {node} {10 ** r.uniform(-6, 2):.3g}" for k, node in enumerate(nodes[wire]) if k]
    for card in d.cards:
        cards.append(re.sub(r"\{(\w)\}", lambda match: r.choice(nodes[match[1]]), card))
    wires = {wire: names for wire, names in nodes.items() if any("{" + wire + "}" in card for card in d.cards)}
    links = [card for card in links if card.split()[1][0] in wires]
    return kind.__name__, whole, top, cards, links, models, wires, shut, d.volts


def ask(program, text, ngspice=False):
    """Each plot as its columns, and what was said of it; nothing where it ended without an answer."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        open(folder + "/d.sp", "w").write("held\n" + text + "\n.end\n")
        try:
            done = subprocess.run([program, "-b", "d.sp"] if ngspice else [program, "d.sp", "out=o.csv", "threads=1"], cwd=folder, capture_output=True, text=True, errors="replace", timeout=60)
        except subprocess.TimeoutExpired:
            return None, "no end"
        said = done.stdout + done.stderr
        if ngspice:
            found = {name[2:-1] if name.startswith("v(") else name: [float(volt)] for name, volt in re.findall(r"(?m)^(\S+) = (\S+)\s*$", said)}
            return [found] if found and "aborted" not in said and "singular" not in said else None, said
        if done.returncode:
            return None, " / ".join(line for line in said.split("\n") if re.search("warning|refused|COMPLETE", line))
        plots = []
        for name in sorted((one for one in os.listdir(folder) if one.startswith("o.csv")), key=lambda one: (len(one), one)):
            rows = list(csv.reader(open(folder + "/" + name)))
            plots.append({one[2:-1] if one.startswith("v(") and one.endswith(")") else one: [float(row[k]) for row in rows[1:]] for k, one in enumerate(rows[0])})
        return plots, "\n".join(line for line in said.split("\n") if re.search("warning|refused|COMPLETE", line))


def main():
    draws, word = int(sys.argv[1]) if len(sys.argv) > 1 else 600, sys.argv[2] if len(sys.argv) > 2 else ""
    seeds = [seed for seed in range(draws) if word in KINDS[seed % len(KINDS)].__name__]

    def judge(seed):
        kind, whole, top, cards, links, models, wires, shut, volts = draw(seed)
        r = random.Random(seed)
        at = lambda value: f".param shut={value}\n"
        nodes = sorted({node for card in whole.split("\n") if card and card[0] in "rmqjzsd" for node in card.split()[1:5] if re.fullmatch(r"w|u|o\w?|c\d?", node)})
        names = lambda node: wires.get(node, [node])

        def truth(value, circuit=whole, names=lambda node: [node]):
            theirs, main = ask(NG, at(value) + circuit + TIGHT + ".control\nset numdgt=12\nop\nprint all\n.endc", True)[0], ask(BEFORE, at(value) + circuit + TIGHT + ".op")[0]
            if not theirs or not main:
                return None
            pairs = {one: (theirs[0].get(one, [None])[0], main[0][one][0]) for node in nodes for one in names(node)}
            return {node: b for node, (a, b) in pairs.items()} if all(a is not None and abs(a - b) <= 1e-4 * abs(b) + 3e-6 for a, b in pairs.values()) else None

        def off(plot, due, row=0):
            return max(((abs(plot[name][row] - volt) / (3e-3 * abs(volt) + 3e-5), name, plot[name][row], volt) for node, volt in due.items() for name in names(node)), default=(0, "", 0, 0))

        due = truth(shut)
        if due is None:
            return seed, kind, ["not judged"], [], ""
        split = "\n".join(top + cards + links) + "\n" + models
        found, said = ask(OURS, at(shut) + split + ".op")
        old, _ = ask(BEFORE, at(shut) + split + ".op")
        main_right = bool(old) and off(old[0], due)[0] <= 1
        words, faults, text = ["main right" if main_right else "main WRONG" if old else "main none"], [], at(shut) + split

        def hold(what, plot, due, row=0):
            worst = off(plot, due, row)
            if worst[0] > 1:
                faults.append(f"{what}: v({worst[1]}) = {worst[2]:.6g} for {worst[3]:.6g}")
            return worst[0] <= 1

        if not found:
            words.append("none")
            if main_right:
                faults.append("op: no point, main has it: " + said.strip().split("\n")[0][:160])
            return seed, kind, words, faults, text
        words.append("right" if hold("op", found[0], due) else "WRONG")
        if words[-1] == "right" and re.search(r"may be off|its level|could not be checked|rounding", said):
            faults.append("op: right, and yet told: " + said.strip()[:160])
        if words[-1] == "WRONG":
            faults[-1] += " | said: " + said.strip()[:160]
            return seed, kind, words, faults, text
        some = r.choice([node for names_ in wires.values() for node in names_])
        for what, deck in (("nodeset", split + f".nodeset v({some})={r.uniform(-1, volts + 1):.3g}\n.op"), ("turned", "\n".join(links[::-1] + cards[::-1] + top) + "\n" + models + ".op")):
            plots, said = ask(OURS, at(shut) + deck)
            hold(what, plots[0], due) if plots else faults.append(f"{what}: no point: {said.strip()[:120]}")
        plots, said = ask(OURS, at(shut) + split + ".tran 1n 100n")
        if plots:
            for row in (0, len(plots[0]["time"]) // 2, -1):
                hold(f"tran, row {row}", plots[0], due, row)
        else:
            its = ask(BEFORE, at(shut) + split + ".tran 1n 100n")[0]
            words.append(f"tran none, main {'has one' if its else 'none'}")
            if its and off(its[0], due)[0] <= 1:
                faults.append("tran lost, main has it right: " + said.strip()[:200])
        # The sweep, there and back, held to single points of OURS, and these to the truth at both ends.
        high = round(r.uniform(0.9, 1.4) * volts, 2)
        values = [round(high * k / 4, 4) for k in range(5)]
        single = [ask(OURS, at(value) + split + ".op")[0] for value in values]
        # With its gates open a wire carries current and its links count; under a milliohm they are raised to one, or ngspice and BEFORE are wrong together, by 4% at the collector of draw 205.
        ends = truth(high, re.sub(r"(?m)^(rl\w+ \S+ \S+) (\S+)$", lambda match: f"{match[1]} {max(float(match[2]), 1e-3)}", split), names)
        asis = truth(high, split, names)  # two open bipolars in a row carry hundreds of amperes, and there the raised link is another circuit: either truth will do
        if ends and single[-1] and not (asis and all(abs(single[-1][0][name][0] - volt) <= 3e-3 * abs(volt) + 3e-5 for name, volt in asis.items())):
            worst = max((abs(single[-1][0][name][0] - volt) / (3e-3 * abs(volt) + 3e-5), name, single[-1][0][name][0], volt) for name, volt in ends.items())
            if worst[0] > 1:
                faults.append(f"op, open: v({worst[1]}) = {worst[2]:.6g} for {worst[3]:.6g}")
        plain = split.replace("dc {shut}", "dc 0")
        if kind not in ("switches",) and "gp" not in " ".join(cards):
            for what, sweep in (("dc up", f"0 {high} {high / 4!r}"), ("dc down", f"{high} 0 {-high / 4!r}")):
                plots, said = ask(OURS, at(shut) + plain + f".dc vg {sweep}")
                if not plots and all(single):
                    faults.append(f"{what}: none, each point alone has one: {said.strip()[:120]}")
                for row, one in enumerate(single if what == "dc up" else single[::-1]):
                    if plots and one:
                        worst = max((abs(plots[0][name][row] - one[0][name][0]) / (3e-3 * abs(one[0][name][0]) + 3e-5), name, plots[0][name][row], one[0][name][0]) for node in nodes for name in names(node))
                        if worst[0] > 1:
                            faults.append(f"{what}, point {row}: v({worst[1]}) = {worst[2]:.6g}, alone {worst[3]:.6g}")
                            break
        plots, said = ask(OURS, at(shut) + split + ".op\n.step param shut list " + " ".join(map(str, values)))
        if plots and len(plots) == len(values):
            for value, plot, one in zip(values, plots, single):
                if one:
                    worst = max((abs(plot[name][0] - one[0][name][0]) / (3e-3 * abs(one[0][name][0]) + 3e-5), name, plot[name][0], one[0][name][0]) for node in nodes for name in names(node))
                    if worst[0] > 1:
                        faults.append(f"step, {value}: v({worst[1]}) = {worst[2]:.6g}, alone {worst[3]:.6g}")
                        break
        elif all(single):
            faults.append(f"step: none, each alone has one: {said.strip()[:120]}")
        node = r.choice(nodes)
        for what, card in (("ac", ".ac dec 1 1 1g"), ("tf", f".tf v({{}}) vg"), ("noise", ".noise v({}) vg dec 1 1 1g")):
            mine, said = ask(OURS, at(shut) + split + card.format(names(node)[0]))
            plain_, _ = ask(OURS, at(shut) + whole + TIGHT + card.format(node))
            its, _ = ask(BEFORE, at(shut) + split + card.format(names(node)[0]))
            if not mine and plain_:
                words.append(f"{what} none, main {'has one' if its else 'none'}")
                if its:
                    faults.append(f"{what} lost, main has one: {said.strip()[:200]}")
            if mine and plain_:
                # A level that is right within reltol moves an exponential by a few percent; a hold left behind, by powers of ten. The links make noise of their own.
                own = (4 * 1.380649e-23 * 300.15 * sum(float(card.split()[3]) for card in links)) ** 0.5
                for here, there in ((f"v({names(node)[0]})_re", f"v({node})_re"), ("onoise_spectrum",) * 2, ("transfer_function",) * 2):
                    if here in mine[0] and there in plain_[0]:
                        a, b = mine[0][here], plain_[0][there]
                        most = max(map(abs, b), default=0)
                        wrong = lambda told: next((f"{x:.4g}, with whole wires {y:.4g}" for x, y in zip(told, b) if abs(x - y) > 0.3 * (abs(y) if what == "noise" else most) + (own if what == "noise" else 1e-6)), None)
                        if wrong(a):
                            told = "none" if not its else "wrong too" if wrong(its[0][here]) else "right"
                            words.append(f"{what} SILENT, main {told}")
                            if told != "wrong too":
                                faults.append(f"{what} silent, main {told}: {here} at {node} {wrong(a)}")
        return seed, kind, words, faults, text

    count, total, shown = collections.defaultdict(collections.Counter), 0, collections.Counter()
    with ThreadPoolExecutor(8) as pool:
        for seed, kind, words, faults, text in pool.map(judge, seeds):
            count[kind].update(words)
            count[kind]["judged"] += words != ["not judged"]
            for fault in faults:
                total += 1
                shape = kind, fault.split(":")[0].split(",")[0]
                count[kind]["fault " + shape[1]] += 1
                shown[shape] += 1
                if shown[shape] <= 2 or 'silent' not in fault:
                    print(f"FAULT {kind}, seed {seed}, {fault}\n" + ("".join(f"      {line}\n" for line in text.strip().split("\n")) if shown[shape] == 1 else ""), end="", flush=True)
    for kind, words in count.items():
        print(kind, dict(words))
    print(f"{len(seeds)} draws, {total} faults")
    return 1 if total else 0


if __name__ == "__main__":
    sys.exit(main())
