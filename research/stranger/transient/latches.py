"""A hundred and eight latches begun by `.ic` under `uic`, beside those of states.py: unequal halves, one node of two, a register whose clock rises at zero, cells behind pass
transistors that are on, triggers inside their window, cells near their balance, two NORs, thyristors, sense amplifiers,
cells of 0.8 and 5 V and with loads of 1 meg to 1 uF; level 1, level 3, BSIM3, BSIM4, bipolars and JFETs.
OURS=<circuit-spice> BEFORE=<circuit-spice of main> NG=<ngspice 47> latches.py [word of a circuit's name]     some six minutes for all
The truth is not what `.ic` asked for, since a write or an edge at time zero moves a cell by right: it is a run in fine steps, ngspice's or, where that gives up, ours, read at the
same end. Right is within a quarter of the supply of it.
Exit 1: BEFORE ends right and ours does not, or ngspice ends right and ours wrong where BEFORE is not wrong as well, so main against itself has none.
Exit 0 is not "nothing is wrong": what is wrong and no fault, for BEFORE is wrong too or it gives up and ngspice is wrong, is named and counted behind the faults:
95 of 1,422 runs on main 7b4ec915 to a print step of 1 ms. With the clocks mended and the three long steps, given-first-guess 02bb2500 against main 61622f92: none wrong for 194, 2,716 right
for 1,614, 10 lost, all of them stops of two bipolar decks, 2,761 runs.
On 26 December 2026 it found what 588 beginnings, 3,000 starts and the first 320 runs of states.py had not: a form that began anew at the full first length
was right at every print step to 10 ns, and from 100 ns on 70 runs ended in a wrong state where main gives up, and 13 of main's right ones were lost."""
import bisect, collections, os, sys
from concurrent.futures import ThreadPoolExecutor
from states import BJT, BSIM3, LEVEL3, NEW, OLD, THYRISTOR, wave
from states import STEPS as SHORT
STEPS = SHORT + ["10m", "100m", "1000m"]  # over 10 ms the grid's own shortest step is long against a cell; no source moves again within the 50 s
V = "vdd vdd 0 1.8\n"
SECONDS = {"p": 1e-12, "n": 1e-9, "u": 1e-6, "m": 1e-3}
OWN_IC = "by the capacitors' own ic"  # ngspice shares such a charge with the transistors' own, we do not: 50 ps are too short to judge it


def cell(a="a", b="b", tag="", wp=(1, 1), wn=(2, 2), l=0.18, supply="vdd"):
    return "".join(f"mp{tag}{i} {o} {g} {supply} {supply} pch w={wp[i]}u l={l}u\nmn{tag}{i} {o} {g} 0 0 nch w={wn[i]}u l={l}u\n" for i, (o, g) in enumerate(((a, b), (b, a))))


def inverter(tag, i, o):
    return f"mp{tag} {o} {i} vdd vdd pch w=2u l=0.18u\nmn{tag} {o} {i} 0 0 nch w=1u l=0.18u\n"


def gate(tag, i, o, on, off):  # a pass gate, open while `on` is high
    return f"mgn{tag} {i} {on} {o} 0 nch w=2u l=0.18u\nmgp{tag} {i} {off} {o} vdd pch w=4u l=0.18u\n"


def register(edge):  # master behind a gate open while the clock is low, slave behind one open while it is high; the slave's node is a
    return (V + f"vck ck 0 pulse(0 1.8 0 {edge} {edge} 1k 2k)\nvcb cb 0 pulse(1.8 0 0 {edge} {edge} 1k 2k)\nvd d 0 0.9\nrd d dd 1k\n" + gate(1, "dd", "m", "cb", "ck") + inverter(1, "m", "n") + inverter(2, "n", "k") + gate(2, "k", "m", "ck", "cb")
            + gate(3, "n", "a", "ck", "cb") + inverter(3, "a", "q") + inverter(4, "q", "r") + gate(4, "r", "a", "cb", "ck") + "cq q 0 5f\n")


def six(bl, blb, word="1.8"):  # a cell behind two pass transistors
    return V + cell() + f"vw w 0 {word}\nmx1 bl w a 0 nch w=1u l=0.18u\nmx2 blb w b 0 nch w=1u l=0.18u\n" + bl + blb


def nand(tag, a, b, o):
    return f"mpa{tag} {o} {a} vdd vdd pch w=2u l=0.18u\nmpb{tag} {o} {b} vdd vdd pch w=2u l=0.18u\nmna{tag} {o} {a} s{tag} 0 nch w=2u l=0.18u\nmnb{tag} s{tag} {b} 0 0 nch w=2u l=0.18u\n"


TRIGGER = V + "vi i 0 {0}\nmp1 u i vdd vdd pch w=4u l=0.18u\nmp2 a i u vdd pch w=4u l=0.18u\nmp3 0 a u vdd pch w=4u l=0.18u\nmn2 a i d 0 nch w=2u l=0.18u\nmn1 d i 0 0 nch w=2u l=0.18u\nmn3 vdd a d 0 nch w=2u l=0.18u\nca a 0 5f\n"
BTRIGGER = BJT + "vcc vcc 0 5\nvi i 0 1.6\nr1 vcc x 4.7k\nr2 vcc a 1k\nr3 x y 10k\nr4 y 0 20k\nre e 0 200\nri i z 100\nq1 x z e qn\nq2 a y e qn\n"
UNEQUAL = BJT + ".model qb npn is=1e-14 bf=40 br=1 rb=5 rc=1 cje=10p cjc=5p tf=0.3n tr=10n\nvcc vcc 0 5\nr1 vcc a 1k\nr2 vcc b 4.7k\nr3 a gb 10k\nr4 b ga 22k\nq1 a ga 0 qn\nq2 b gb 0 qb\n"
NOR = V + "vs s 0 0\nvr r 0 0\nmp1 u s vdd vdd pch w=4u l=0.18u\nmp2 a b u vdd pch w=4u l=0.18u\nmn1 a s 0 0 nch w=1u l=0.18u\nmn2 a b 0 0 nch w=1u l=0.18u\nmp3 t r vdd vdd pch w=4u l=0.18u\nmp4 b a t vdd pch w=4u l=0.18u\nmn3 b r 0 0 nch w=1u l=0.18u\nmn4 b a 0 0 nch w=1u l=0.18u\n"
LOADS = "ca a 0 1f\ncb b 0 1f\n"
HIGH, ONE_HIGH, ONE_LOW = ("v(a)=1.8 v(b)=0", "v(a)=0 v(b)=1.8"), ("v(a)=1.8", "v(b)=1.8"), ("v(a)=0 v(vdd)=1.8", "v(b)=0 v(vdd)=1.8")
NEAR = ("v(a)=0.95 v(b)=0.85", "v(a)=0.85 v(b)=0.95")
FAST, MID, SLOW = ("10p", "200n"), ("2n", "2u"), ("200p", "20u")  # the step and the end of the run that is the truth
JF = ".model jn njf vto=-2 beta=1m lambda=0.02 cgs=2p cgd=1p is=1e-14\n"
HV = "".join(f".model {n} {n[0]}mos level=8 version=3.3.0 tox=12n vth0={v}\n" for n, v in (("nch", 0.8), ("pch", -0.9)))
CIRCUITS = {}
for kind, models in (("MOS1", OLD), ("level 3", LEVEL3), ("BSIM3", BSIM3), ("BSIM4", NEW)):
    CIRCUITS[f"cell of unequal halves, {kind}"] = (models + V + cell(wp=(1, 3), wn=(6, 0.5)) + "ca a 0 1f\ncb b 0 20f\n", HIGH, 1.8, FAST)
    CIRCUITS[f"cell, one node high, {kind}"] = (models + V + cell() + LOADS, ONE_HIGH, 1.8, FAST)
    CIRCUITS[f"unequal cell, one node low, {kind}"] = (models + V + cell(wp=(1, 3), wn=(6, 0.5)) + LOADS, ONE_LOW, 1.8, FAST)
    CIRCUITS[f"cell given 0.1 V apart, {kind}"] = (models + V + cell() + LOADS, NEAR, 1.8, FAST)
    CIRCUITS[f"register, edge at zero, {kind}"] = (models + register("10p"), ("v(m)=0 v(n)=1.8 v(k)=0 v(a)=0 v(q)=1.8 v(r)=0", "v(m)=1.8 v(n)=0 v(k)=1.8 v(a)=1.8 v(q)=0 v(r)=1.8"), 1.8, FAST)
    CIRCUITS[f"register, slow edge at zero, slave alone given, {kind}"] = (models + register("1n"), ("v(n)=1.8 v(q)=1.8", "v(m)=1.8 v(a)=1.8 v(k)=1.8"), 1.8, FAST)
    CIRCUITS[f"cell read, bit lines held, {kind}"] = (models + six("vbl bl 0 1.8\n", "vblb blb 0 1.8\n"), HIGH, 1.8, FAST)
    CIRCUITS[f"cell read, bit lines of 50 fF, {kind}"] = (models + six("cbl bl 0 50f\n", "cblb blb 0 50f\n"), tuple(s + " v(bl)=1.8 v(blb)=1.8" for s in HIGH), 1.8, FAST)
    CIRCUITS[f"cell written over, {kind}"] = (models + six("vbl bl 0 0\n", "vblb blb 0 1.8\n"), HIGH, 1.8, FAST)
    CIRCUITS[f"cell, word line rises at zero, {kind}"] = (models + six("vbl bl 0 1.8\n", "vblb blb 0 1.8\n", "pulse(0 1.8 0 20p 20p 1k 2k)"), HIGH, 1.8, FAST)
    CIRCUITS[f"trigger of six, its input in the window, {kind}"] = (models + TRIGGER.format(0.9), ("v(a)=1.8", "v(a)=0"), 1.8, FAST)
    CIRCUITS[f"trigger of six, inner nodes given, {kind}"] = (models + TRIGGER.format(0.9), ("v(a)=1.8 v(u)=1.8 v(d)=1", "v(a)=0 v(u)=0.8 v(d)=0"), 1.8, FAST)
    CIRCUITS[f"trigger of six, a given 1.1 or 0.7, {kind}"] = (models + TRIGGER.format(0.9), ("v(a)=1.1", "v(a)=0.7"), 1.8, FAST)
    CIRCUITS[f"two NORs, {kind}"] = (models + NOR, HIGH, 1.8, FAST)
    CIRCUITS[f"cell, by the capacitors' own ic, {kind}"] = (models + V + cell() + "ca a 0 1f ic={0}\ncb b 0 1f ic={1}\n", ((1.8, 0), (0, 1.8)), 1.8, FAST)
    CIRCUITS[f"cell behind a coil of 1 nH, {kind}"] = (models + V + "ls vdd vi 1n\nci vi 0 1p\n" + cell(supply="vi") + LOADS, tuple(s + " v(vi)=1.8" for s in HIGH), 1.8, FAST)
    CIRCUITS[f"cell with loads of 1 meg, {kind}"] = (models + V + "ra vdd a 1meg\nrb vdd b 1meg\nmna a b 0 0 nch w=2u l=0.18u\nmnb b a 0 0 nch w=2u l=0.18u\nca a 0 2f\ncb b 0 2f\n", HIGH, 1.8, MID)
    CIRCUITS[f"cell with 10 pF on its nodes, {kind}"] = (models + V + cell() + "ca a 0 10p\ncb b 0 10p\n", HIGH, 1.8, SLOW)
    CIRCUITS[f"cell at 0.8 V, {kind}"] = (models + "vdd vdd 0 0.8\n" + cell() + "ca a 0 1f\ncb b 0 1f\n", ("v(a)=0.8 v(b)=0", "v(a)=0 v(b)=0.8"), 0.8, ("50p", "1u"))
    CIRCUITS[f"two NANDs, one node given, {kind}"] = (models + V + "vs s 0 1.8\nvr r 0 1.8\n" + nand(1, "s", "b", "a") + nand(2, "r", "a", "b"), ("v(a)=1.8", "v(b)=1.8"), 1.8, FAST)
    CIRCUITS[f"four inverters in a ring, two nodes given, {kind}"] = (models + V + inverter(1, "a", "b") + inverter(2, "b", "c") + inverter(3, "c", "d") + inverter(4, "d", "a"), ("v(a)=1.8 v(c)=1.8", "v(b)=1.8 v(d)=1.8"), 1.8, FAST)
    CIRCUITS[f"sense amplifier, its foot opens at zero, {kind}"] = (models + V + "vf f 0 pulse(0 1.8 0 50p 50p 1k 2k)\nvg pg 0 pulse(1.8 0 0 50p 50p 1k 2k)\nmt t f 0 0 nch w=4u l=0.18u\nmh h pg vdd vdd pch w=8u l=0.18u\nmp1 a b h vdd pch w=2u l=0.18u\nmn1 a b t 0 nch w=2u l=0.18u\nmp2 b a h vdd pch w=2u l=0.18u\nmn2 b a t 0 nch w=2u l=0.18u\nca a 0 20f\ncb b 0 20f\n",
                                                              ("v(a)=1 v(b)=0.8 v(h)=0.9 v(t)=0.9", "v(a)=0.8 v(b)=1 v(h)=0.9 v(t)=0.9"), 1.8, FAST)
    CIRCUITS[f"a cell drives a cell through a gate, {kind}"] = (models + V + "vck ck 0 1.8\nvcb cb 0 0\n" + cell("a", "b", "x", wp=(1, 1), wn=(1, 1)) + cell("c", "d", "y", wp=(4, 4), wn=(6, 6)) + gate(1, "c", "a", "ck", "cb") + "ca a 0 1f\ncc c 0 1f\n", ("v(a)=1.8 v(d)=1.8", "v(b)=1.8 v(c)=1.8"), 1.8, FAST)
CIRCUITS |= {
    "flip-flop of unequal halves": (UNEQUAL, ("v(a)=0.1 v(b)=5", "v(a)=5 v(b)=0.1"), 5, SLOW),
    "flip-flop of unequal halves, a node": (UNEQUAL, ("v(b)=5", "v(a)=5"), 5, SLOW),
    "flip-flop of unequal halves, bases": (UNEQUAL, ("v(ga)=0.75", "v(gb)=0.75"), 5, SLOW),
    "trigger of bipolars, a alone": (BTRIGGER, ("v(a)=1.6", "v(a)=5"), 5, SLOW),
    "trigger of bipolars, x alone": (BTRIGGER, ("v(x)=4", "v(x)=1.1"), 5, SLOW),
    "trigger of bipolars, e in between": (BTRIGGER, ("v(x)=3 v(y)=1.5 v(e)=0.9", "v(x)=2 v(y)=1 v(e)=0.9"), 5, SLOW),
    "flip-flop behind switches that are on": (BJT + "vcc vcc 0 5\nr1 vcc a 1k\nr2 vcc b 1k\nr3 a gb 10k\nr4 b ga 10k\nq1 a ga 0 qn\nq2 b gb 0 qn\nvb g 0 1.2\nrg g h 4.7k\nq3 a h s qn\ncs s 0 10p\n", ("v(a)=0.1 v(b)=5 v(s)=0.1", "v(a)=5 v(b)=0.1 v(s)=0.4"), 5, SLOW),
    "thyristor, the anode alone": (THYRISTOR, ("v(a)=1", "v(a)=20"), 20, SLOW),
    "thyristor, the gate alone": (THYRISTOR, ("v(g)=0.75", "v(g)=0"), 20, SLOW),
    "comparator with hysteresis": ("vcc vcc 0 5\nvi i 0 2.5\nr1 a p 100k\nr2 p r 10k\nvr r 0 2.5\nb1 o 0 v=2.5+2.5*tanh(1000*(v(p)-v(i)))\nro o a 100\nca a 0 10p\ncp p 0 1p\n", ("v(a)=5 v(p)=2.7", "v(a)=0 v(p)=2.3"), 5, SLOW),
    "cell of 5 V, BSIM3": (HV + "vdd vdd 0 5\n" + cell(l=0.6) + "ca a 0 5f\ncb b 0 5f\n", ("v(a)=5 v(b)=0", "v(a)=0 v(b)=5"), 5, FAST),
    "cell of 5 V given its balance less 50 mV, BSIM3": (HV + "vdd vdd 0 5\n" + cell(l=0.6) + "ca a 0 5f\ncb b 0 5f\n", ("v(a)=2.05 v(b)=2", "v(a)=2 v(b)=2.05"), 5, FAST),
    "flip-flop of JFETs": (JF + "vdd vdd 0 12\nvss vss 0 -6\nr1 vdd a 4.7k\nr2 vdd b 4.7k\nr3 a gb 100k\nr4 gb vss 100k\nr5 b ga 100k\nr6 ga vss 100k\nj1 a ga 0 jn\nj2 b gb 0 jn\n", ("v(a)=1 v(b)=11 v(ga)=0 v(gb)=-3", "v(a)=11 v(b)=1 v(ga)=-3 v(gb)=0"), 12, SLOW),
    "flip-flop with 1 uF on its nodes": (BJT + "vcc vcc 0 5\nr1 vcc a 1k\nr2 vcc b 1k\nr3 a gb 10k\nr4 b ga 10k\nq1 a ga 0 qn\nq2 b gb 0 qn\nca a 0 1u\ncb b 0 1u\n", ("v(a)=0.1 v(b)=5", "v(a)=5 v(b)=0.1"), 5, ("2u", "200m")),
    "flip-flop with coils in its collectors": (BJT + "vcc vcc 0 5\nr1 vcc x 1k\nl1 x a 1u\nr2 vcc y 1k\nl2 y b 1u\nr3 a gb 10k\nr4 b ga 10k\nq1 a ga 0 qn\nq2 b gb 0 qn\n", ("v(a)=0.1 v(b)=5 v(x)=0.1 v(y)=5", "v(a)=5 v(b)=0.1 v(x)=5 v(y)=0.1"), 5, SLOW),
    "a transistor's latch-up between wells": (BJT + "vdd vdd 0 3.3\nrw vdd nw 2k\nrs ps 0 1k\nq1 ps nw vdd qp\nq2 nw ps 0 qn\nrl vdd a 100\nq3 a ps 0 qn\n", ("v(nw)=2.5 v(ps)=0.8", "v(nw)=3.3 v(ps)=0"), 3.3, SLOW),
}


def deck(name, which):
    cards, given, *_ = CIRCUITS[name]
    return f"{name}\n{cards.format(*given[which])}" if OWN_IC in name else f"{name}\n{cards}.ic {given[which]}\n"


def main():
    programs = {who: os.environ[who] for who in ("OURS", "BEFORE", "NG")}
    starts = [(name, which) for name in CIRCUITS if " ".join(sys.argv[1:]) in name for which in (0, 1)]
    runs = [(name, which, step) for name, which in starts for step in STEPS if not (OWN_IC in name and step == "1p")]

    def fine(start):
        step, end = CIRCUITS[start[0]][3]
        return next(filter(None, (wave(programs[who], deck(*start), who == "NG", f"{step} {end} 0 {step}") for who in programs if who != "OURS")), None) or \
            wave(programs["OURS"], deck(*start), False, f"{step} {end} 0 {step}")

    def ask(run):
        name, which, step = run
        length = int(step[:-1]) * 50
        found = {who: wave(program, deck(name, which), who == "NG", f"{step} {length}{step[-1]}") for who, program in programs.items()}
        return {who: x and x[1][-1] for who, x in found.items()}, length * SECONDS[step[-1]]

    def said(volts, right, supply):
        return "none" if volts is None else "right" if abs(volts - right) < 0.25 * supply else "wrong"

    with ThreadPoolExecutor(4) as pool:
        truths, ends = dict(zip(starts, pool.map(fine, starts))), dict(zip(runs, pool.map(ask, runs)))
    table, faults, judged, shared = collections.Counter(), 0, 0, collections.defaultdict(list)
    for (name, which, step), (volts, end) in ends.items():
        if truths[name, which] is None:
            continue
        times, wave_there = truths[name, which]
        right = wave_there[min(bisect.bisect_left(times, end), len(times) - 1)]
        ours, before, ngspice = (said(volts[who], right, CIRCUITS[name][2]) for who in ("OURS", "BEFORE", "NG"))
        judged += 1
        table[f"main {before}, ours {ours}", step] += 1
        table[f"ngspice {ngspice}", step] += 1
        fault = before == "right" != ours or ngspice == "right" and ours == "wrong" != before
        if ours == "wrong" and not fault:
            shared[name, which + 1, "too" if before == "wrong" else "gives up"].append((step, ngspice))
        if fault:
            faults += 1
            print(f"FAULT {name}, {which + 1}, {step}: " + ", ".join(f"{who} {'none' if v is None else f'{v:.2f}'}" for who, v in volts.items()) + f" for {right:.2f}")
    print("without a truth:", ", ".join(f"{name}, {which + 1}" for (name, which), x in truths.items() if x is None) or "none")
    print(f"{'':28}" + "".join(f"{step:>6}" for step in STEPS))
    for what in sorted({what for what, _ in table}):
        print(f"{what:28}" + "".join(f"{table[what, step]:6}" for step in STEPS))
    for (name, which, before), steps in shared.items():
        print(f"wrong, main {before}: {name}, {which}: " + " ".join(step + ("" if ngspice == "wrong" else f" (ngspice {ngspice})") for step, ngspice in steps))
    more = [(before, ngspice) for (_, _, before), steps in shared.items() for _, ngspice in steps]
    print(f"{faults} faults in {judged} runs; {len(more)} more are wrong, {sum(before == 'too' for before, _ in more)} on main too and {sum(ngspice == 'wrong' for _, ngspice in more)} in ngspice as well")
    return faults > 0


if __name__ == "__main__":
    sys.exit(main())
