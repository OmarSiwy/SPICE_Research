"""`.option rshunt`, `gshunt` and `cshunt`: a load from every node to ground that makes no noise and stands in no list. Drawn circuits whose own elements are called r1, r2, c1 and so on, with a subcircuit, diodes and transistors, and one to three of the options.
OURS=<circuit-spice> BEFORE=<circuit-spice> [NG=<ngspice with XSPICE, 45>] shunts.py [draws, 150]     through busy.sh; `shunts.py sweep` looks for signals alone
Oracles: the same circuit with a resistor of `noisy=0` or a capacitor written from each node to ground under names of the judge's own (`ryy1`, `cyy1`), to 1e-9 in every column that the deck has, and with no other column; BEFORE's bytes where a deck asks
for no noise and no list; and ngspice, which knows rshunt alone, for the noise, to a thousandth. Exit 1: a fault."""
import collections, csv, itertools, os, random, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

OURS, BEFORE, NG = os.environ["OURS"], os.environ["BEFORE"], os.environ.get("NG")
ASKED = {
    "noise": ".noise v(o) v1 dec 1 1 1g", "noise at a source": ".noise v(b,o) v1 dec 1 1 1g", "sens": ".sens v(o)", "sens ac": ".sens v(o) ac dec 1 1k 1meg", "op": ".op", "ac": ".ac dec 1 1 1g", "dc": ".dc v1 0 1 .25", "tran": ".tran 10n 1u", "tf": ".tf v(o) v1", "pz": ".pz a 0 o 0 vol pol",
    "noise, stepped": ".noise v(o) v1 dec 1 1 1g\n.step r1 1k 3k 1k", "op, stepped": ".op\n.step r1 1k 3k 1k", "op, mc": ".op\n.mc 3 .05 seed=3", "noise, mc": ".noise v(o) v1 dec 1 1 1g\n.mc 3 .05 seed=3", "noise, two temperatures": ".noise v(o) v1 dec 1 1 1g\n.temp 0 85",
    "pss": ".pss 1meg 64", "pnoise": ".pnoise v(o) v1 dec 1 1k 100k 1meg", "hbnoise": ".hb 1meg 4\n.hbnoise v(o) v1 dec 1 1k 100k", "trannoise": ".tran 10n 1u\n.trannoise v(o)", "tran and noise": ".tran 10n 1u\n.noise v(o) v1 dec 1 1 1g",
}

# For signals alone: every element that brings something the deck did not write, beside every analysis and every pair of them.
ELEMENTS = {"none":"","K":"l3 b e2 3n\nl4 e3 0 7n\nk1 l3 l4 .5","K three":"l3 b e2 3n\nl4 e3 0 7n\nl5 e4 0 5n\nk1 l3 l4 .5\nk2 l4 l5 .3","T":"t1 b 0 e2 0 z0=50 td=1n\nr5 e2 0 50","O":"o1 b 0 e2 0 o\n.model o ltra r=1 l=1n c=1p len=1\nr5 e2 0 50","S":"s1 b e2 a 0 sm\n.model sm sw vt=.5\nr5 e2 0 1k","H F":"vs b e2 0\nr5 e2 0 1k\nh1 e3 0 vs 10\nf1 e3 0 vs 2\nr6 e3 0 1k","E poly":"e1 e2 0 poly(2) b 0 a 0 0 1 1\nr5 e2 0 1k","B":"b1 e2 0 v=v(b)*2+i(v1)\nr5 e2 0 1k","MOS":"m1 e2 b 0 0 n w=2u l=1u\nr5 d e2 1k\n.model n nmos level=1 rd=10 rs=10","BJT":"q1 e2 b 0 q\nr5 d e2 1k\n.model q npn rb=10 rc=5 re=1","BSIM4":"m1 e2 b 0 0 n w=2u l=.1u\nr5 d e2 1k\n.model n nmos level=14","D":"d1 b e2 dd\nr5 e2 0 1k\n.model dd d rs=5","U":"u1 b e2 0 u l=1\n.model u urc rperl=1k cperl=1p\nr5 e2 0 1k","hot hicum":"n1 d b 0 0 x\n.model x hicuml2va flsh=2 rth=500","sub K":"x1 b e2 s\n.subckt s p q\nl1 p 0 1u\nl2 q 0 1u\nk1 l1 l2 .5\n.ends\nr5 e2 0 1k"}
PAIRED = {"noise":".noise v(o) v1 dec 1 1 1g","tran":".tran 10n 300n","op":".op","ac":".ac dec 1 1 1g","sens":".sens v(o)","trannoise":".tran 10n 300n\n.trannoise v(o)","pnoise":".pnoise v(o) v1 dec 1 1k 10k 1meg","hbnoise":".hb 1meg 4\n.hbnoise v(o) v1 dec 1 1k 10k","pss":".pss 1meg 64","dc":".dc v1 0 1 .5","mc":".op\n.mc 3 .05","step":".op\n.step rl 1k 3k 1k","tf":".tf v(o) v1","pz":".pz a 0 o 0 vol pol"}


def sweep():
    """Each run three times, for on 26 December the same deck ended with signal 11 in 12 of 30 runs."""
    base = "v1 a 0 dc .7 ac 1 sin(.7 .1 1meg)\nr1 a b 1k\nr2 b 0 10k\nrl d o 5k\nvdd d 0 1.8\nc2 o 0 1p\n"
    jobs = [(element, asked, option) for element in ELEMENTS for asked in [(one,) for one in PAIRED] + list(itertools.permutations(PAIRED, 2)) for option in ("rshunt=1e6", "gshunt=1u", "cshunt=1p")]

    def ask(job):
        text = f"{base}{ELEMENTS[job[0]]}\n.options {job[2]}\n" + "\n".join(PAIRED[one] for one in job[1])
        return job, {str(run(OURS, text)[:2]) for _ in range(3)}

    faults = 0
    with ThreadPoolExecutor(8) as pool:
        for (element, asked, option), said in pool.map(ask, jobs):
            if len(said) > 1 or any(one.startswith("(-") for one in said):
                faults += 1
                print(f"FAULT {element}, {'+'.join(asked)}, {option}: " + ("a signal" if any(one.startswith("(-") for one in said) else "another answer each time"))
    print(f"{len(jobs)} decks, each three times: {faults} faults")
    return 1 if faults else 0


def draw(seed):
    """The cards, the options, and the same options as elements."""
    r = random.Random(f"shunts {seed}")
    g = lambda low, high: f"{10 ** r.uniform(low, high):.3g}"
    cards = [f"v1 a 0 dc {r.uniform(0.5, 1.2):.3g} ac 1 sin(0.8 0.1 1meg)", f"r1 a b {g(3, 6)}", f"r2 b 0 {g(4, 8)}", f"c1 b 0 {g(-13, -11)}", f"rl d o {g(3, 5)}", "vdd d 0 1.8", f"c2 o 0 {g(-13, -11)}"]
    nodes, inner = ["a", "b", "o", "d"], []
    cards.append(r.choice((f"m1 o b 0 0 n w={g(0, 1)}u l=1u", f"d1 b o dd\nr3 o 0 {g(3, 6)}", f"r3 b o {g(3, 6)}", "g1 o 0 b 0 1e-4", f"l3 b e2 {g(-9, -6)}\nr5 e2 0 {g(3, 5)}\nl4 e3 0 {g(-9, -6)}\nr6 e3 0 {g(2, 4)}\nk1 l3 l4 .5", f"q1 o b 0 q\nr4 b d {g(5, 6)}")))
    nodes += ["e2", "e3"] if "k1 " in cards[-1] else []
    if r.random() < 0.5:
        cards.append(f"x1 b o s\n.subckt s p q\nr1 p m {g(3, 6)}\nc1 m 0 {g(-13, -11)}\nr2 m q {g(3, 6)}\n.ends")
        nodes.append("x1.m")
    if r.random() < 0.3:
        cards.append(f"l1 o e {g(-9, -6)}\nr9 e 0 {g(3, 5)}")
        nodes.append("e")
    cards.append(".model n nmos level=1 vto=.4 kp=100u\n.model dd d is=1e-14\n.model q npn is=1e-16 bf=100")
    which = r.choice((("rshunt",), ("rshunt",), ("gshunt",), ("cshunt",), ("rshunt", "cshunt"), ("gshunt", "cshunt"), ("rshunt", "gshunt"), ("rshunt", "gshunt")))
    values = {"rshunt": g(4, 12), "gshunt": g(-12, -4), "cshunt": g(-15, -11)}
    # The subcircuit's inner node is reached from outside through a wire of its own: the elements stand inside.
    form = {"rshunt": lambda node, tag: f"ryy{tag} {node} 0 {values['rshunt']} noisy=0", "gshunt": lambda node, tag: f"ryg{tag} {node} 0 {1 / float(values['gshunt'])!r} noisy=0", "cshunt": lambda node, tag: f"cyy{tag} {node} 0 {values['cshunt']}"}
    written = "\n".join(cards)
    for one in which:
        written = written.replace(".ends", form[one]("m", "9") + "\n.ends")
        written += "\n" + "\n".join(form[one](node, str(k)) for k, node in enumerate(nodes) if "." not in node)
    return "\n".join(cards), ".options " + " ".join(f"{one}={values[one]}" for one in which), written, which


def run(program, text):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        open(folder + "/d.sp", "w").write(f"shunts\n{text}\n.end\n")
        try:
            done = subprocess.run([program, "d.sp", "out=o.csv", "threads=1"], cwd=folder, capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            return "late", {}, "", 0
        files = {name: list(csv.reader(open(f"{folder}/{name}"))) for name in sorted(os.listdir(folder)) if name != "d.sp"}
        said = done.stdout + done.stderr
        count = re.search(r"(\d+) elements", said)
        return done.returncode, files, "\n".join(line for line in said.split("\n") if " elements" not in line), int(count[1]) if count else -1


def theirs(text):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        open(folder + "/n.sp", "w").write(f"shunts\n{text}\n.control\nset wr_singlescale\nset numdgt=12\nnoise v(o) v1 dec 1 1 1g\nsetplot noise1\nwrdata n.txt onoise_spectrum\n.endc\n.end\n")
        subprocess.run([NG, "-b", "n.sp"], cwd=folder, capture_output=True, timeout=60)
        return [[float(value) for value in line.split()] for line in open(folder + "/n.txt")] if os.path.exists(folder + "/n.txt") else None


def main():
    draws = int(sys.argv[1]) if len(sys.argv) > 1 else 150
    jobs = [(seed, what) for seed in range(draws) for what in ASKED]
    count, faults, shown = collections.Counter(), 0, collections.Counter()

    def ask(job):
        seed, what = job
        cards, option, written, which = draw(seed)
        return job, which, option, cards, run(OURS, f"{cards}\n{option}\n{ASKED[what]}"), run(OURS, f"{written}\n{ASKED[what]}"), run(BEFORE, f"{cards}\n{option}\n{ASKED[what]}"), run(OURS, f"{cards}\n{ASKED[what]}"), run(BEFORE, f"{cards}\n{ASKED[what]}") if what == "sens" else None, theirs(f"{cards}\n{option}") if NG and what == "noise" and which == ("rshunt",) else None

    with ThreadPoolExecutor(8) as pool:
        for (seed, what), which, option, cards, new, due, old, bare, old_bare, there in pool.map(ask, jobs):
            bad = []
            count[{0: "whole", 1: "not complete", 2: "refused"}.get(new[0], str(new[0]))] += 1
            if new[0] != due[0]:
                bad.append(f"exit {new[0]}, written out {due[0]}: {(new[2] + due[2])[-120:]!r}")
            if new[3] != bare[3]:
                bad.append(f"{new[3]} elements, the deck has {bare[3]}")
            for name, rows in new[1].items():  # what the deck wrote stands in the list with the option as without it
                if what == "sens" and rows and bare[1].get(name) and set(bare[1][name][0]) - set(rows[0]):
                    bad.append(f"lost {sorted(set(bare[1][name][0]) - set(rows[0]))[:4]}")
                other = due[1].get(name)
                if not rows or not other:
                    continue
                if len(set(rows[0])) != len(rows[0]):
                    bad.append(f"a column twice: {[one for one, times in collections.Counter(rows[0]).items() if times > 1][:3]}")
                plain = lambda word: re.search(r"(?i)\b[rc]y[yg]\d|[rc]y[yg]\d", word)
                want = [one for one in other[0] if not plain(one)]
                if rows[0] != want:
                    bad.append(f"columns: more {[one for one in rows[0] if one not in want][:3]}, fewer {[one for one in want if one not in rows[0]][:3]}")
                if what.endswith("mc"):  # more elements, other draws
                    continue
                for at, one in enumerate(rows[0]):
                    if one not in other[0] or len(rows) != len(other):
                        continue
                    k = other[0].index(one)
                    mine, his = [float(row[at]) for row in rows[1:]], [float(row[k]) for row in other[1:]]
                    largest = max(map(abs, his), default=0)
                    loose = 1e-4 if what.startswith(("tran", "pss", "pnoise", "hb")) else 1e-6
                    if any(abs(x - y) > loose * max(abs(y), (1e-2 if loose > 1e-5 else 1e-6) * largest) + 1e-15 * ("noise" not in what) for x, y in zip(mine, his)):
                        worst = max(abs(x - y) / (abs(y) or 1) for x, y in zip(mine, his))
                        bad.append(f"{one} is off by {worst:.1e} from the circuit written out")
                        break
            if what in ("op", "ac", "dc", "tran", "tf", "pz", "pss", "op, stepped", "op, mc"):
                count["held to BEFORE"] += 1
                # Of rshunt and gshunt in one deck main ad266708 drops the first; the circuit written out is the oracle there.
                if new[:3] != old[:3] and not {"rshunt", "gshunt"} <= set(which):
                    bad.append("not the bytes of BEFORE")
            if what == "sens" and bare[0] == 0 and old_bare[1] != bare[1]:
                bad.append("without the option, not BEFORE's list")
            if there:
                rows = new[1]["o.csv"]
                off = max(abs(float(row[rows[0].index("onoise_spectrum")]) / value[1] - 1) for row, value in zip(rows[1:], there)) if len(rows) - 1 == len(there) else 9
                count["held to ngspice"] += 1
                if off > 1e-3:
                    bad.append(f"noise off by {off:.1e} from ngspice")
            for words in bad:
                faults += 1
                kind = what, re.sub(r"[\d.e+-]+", "#", words)[:30]
                shown[kind] += 1
                if shown[kind] == 1:
                    print(f"FAULT {what}, draw {seed}, {option}: {words}\n" + "".join(f"      {line}\n" for line in cards.split("\n")), end="", flush=True)
    for (what, words), times in shown.items():
        print(f"{times} times {what}: {words}")
    print(f"{len(jobs)} runs, {faults} faults; {dict(count)}")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(sweep() if "sweep" in sys.argv else main())
