"""Op-amps and references as makers write them, in `.tran`, with nothing moving or a slow input: does a run stay where its circuit stands? The other end of falsesteps.py: a rule that
refuses a step has it cut, and the rounding of a capacitor's current grows as the step shrinks, until behind a gain a femtofarad's is kilovolts.
OURS=<circuit-spice> BEFORE=<circuit-spice of main> [NG=<ngspice 47>] atrest.py [how many draws, 150]     some two minutes
An amplifier here has its stages about a reference node that a source holds; a limiter into a slow node; a stage behind 1 fF to 1 pF; one of high gain with a microfarad across its divider;
and an output through a resistor. The slow node is sized so that all others are ten times faster and more at unity gain, so the loop is stable and what grows is rounding. It is a follower,
an inverter, or stands behind a diode as a reference. Beside most stands what differentiates: femtofarads in series behind a gain, and
a gain behind them. Five runs more are solver's, of three op-amps: on `limiter 118` main 61622f92 says 382,561 V for 0.039, and on `693` the strict form of 26 December 2026
(strict-steps 62e66cbe) -6,245 V for next to nothing, both with nothing moving and both complete; on `107, 1p` both say 3,042 V.
The truth: the operating points at tight tolerances of the first input and of the last. A node is off by what it goes beyond the two, anywhere in the run, in units of what Newton may leave
of it, 1e-3 of its volts and 1 uV; a circuit counts by its furthest node. A slow input goes over in half of the run and then holds;
the stages inside rightly leave the two points then, and only the output is judged.
Exit 1: OURS is over twice as far off as BEFORE and by more than ten units, gives up where BEFORE ends, or runs away: with nothing moving it is off by over a thousand units and 0.1 V, whatever
BEFORE does. 26 December 2026, 605 circuits, against main 61622f92: main itself 5, of which 3 are solver's and 2 followers of these draws; strict-steps 62e66cbe 5, of which 4 are
solver's, and it ends 32 that main gives up on. ngspice runs away on two of solver's five too."""
import collections, os, random, re, sys, tempfile, resource, subprocess
from concurrent.futures import ThreadPoolExecutor
TIGHT = ".options reltol=1e-9 vntol=1e-12 abstol=1e-9\n"
RUNS = ((5e-9, 1e-6), (1e-12, 1e-9), (5e-11, 1e-8), (1e-6, 1e-3))  # rounding speaks in short steps
LIMITER, OPAMP_693, OPAMP_107 = """vs s mid 0.299
e1 mid 0 z 0 1
rz z 0 1k
r14 mid 0 1t
r1 s p 10
r3 o q 10k
r4 q mid 10k
b1 mid x i='min(max(1u*(v(p)-v(q)),-1m),1m)'
r5 x mid 1meg
g0 mid c x mid 10m
r15 c mid 1meg
c3 c mid 1n
g1 mid u c mid 87
r6 u mid 1
c1 u w 16u
r7 w u 10k
r8 w mid 10k
g3 mid y w mid 3.8
r9 y mid 1
c2 v mid 20f
r10 y v 1k
g4 mid t v mid 100
r11 t mid 1
r12 t o 10k
r13 o mid 2k
""", """vi ip 0 0.267
eref r 0 z 0 1
rz z 0 1k
g1 r a ip in 119m
ra a r 100k
g2 r b a r 33u
rb b r 10meg
e3 h r b r 100k
r9 h m 1
r10 m r 1u
go 0 o m r 1m
ro o 0 1k
d1 o 0 d
d2 b r d
q1 a2 in e 0 n
re e 0 100k
ra2 a2 r 1meg
.model d d is=1e-15
.model n npn level=1 bf=1e6
rf o in 10k
rg in 0 10k
ca a a3 1u
rc a3 r 1k
g4 r y a3 r 100
ry y r 1
cy y y2 10f
r2 y2 r 100
g5 r w y2 r 10
rw w r 1
""", """vi ip 0 0.161
eref r 0 z 0 1
rz z 0 1k
g1 r a ip in 119m
ra a r 100k
g2 r b a r 100u
rb b r 100meg
e3 h r b r 100k
r9 h m 10
r10 m r 1u
go 0 o m r 2.5m
ro o 0 1k
d1 o 0 d
d2 b r d
q1 a2 in e 0 n
re e 0 100k
ra2 a2 r 1meg
.model d d is=1e-15
.model n npn level=1 bf=1e6
rf o in 10k
rg in 0 10k
ca a a3 100u
rc a3 r 1k
g4 r y a3 r 10
ry y r 1
cy y y2 10f
r2 y2 r 100
g5 r w y2 r 10
rw w r 1
"""
SOLVERS = {"limiter 118": (LIMITER, 1), "693": (OPAMP_693, 0), "693, 1p": (OPAMP_693, 1), "107": (OPAMP_107, 0), "107, 1p": (OPAMP_107, 1)}  # the cards and the run of RUNS


def amplifier(draw, home):
    """From `p` and `n` to `o`, about `mid`, its load to `home`."""
    any_of = lambda *values: draw.choice(values)
    slope, gain, ohms, farads, out = any_of(1e-5, 1e-4, 1e-3), any_of(1, 10, 87), any_of(1e3, 1e4), any_of(1e-15, 1e-14, 1e-13, 1e-12), any_of(10, 1e3, 1e4)
    slow = slope * gain * 10 * ohms * farads * 10 ** draw.uniform(0.3, 2)  # the slow node's capacitance: unity gain at a tenth of the next pole or lower
    first = any_of(f"i='min(max({slope:g}*(v(p)-v(n)),-1m),1m)'", f"i='1m*tanh({slope / 1e-3:g}*(v(p)-v(n)))'")
    # The limiter's node with no capacitor at all, as most makers leave it, and the slow one behind it; or the two in one.
    bare = f"rl1 l mid 1meg\ngl mid x l mid 1u\n" if draw.random() < 0.7 else ""
    beside = f"cd y d1 {any_of('1f', '10f', '100f')}\nrd d1 mid 100\ngd mid d2 d1 mid {any_of(1, 10, 100)}\nre d2 mid 1\n" if draw.random() < 0.7 else ""
    return beside + (f"emid mid 0 zz 0 1\nrzz zz 0 1k\nb1 mid {'l' if bare else 'x'} {first}\n{bare}rx x mid {any_of('1meg', '100meg', '1g')}\ncx x mid {slow:.4g}\n"
            f"g2 mid y x mid {1 / ohms:g}\nry y mid {ohms:g}\ncy y mid {farads:g}\ng3 mid u y mid {gain}\nru u mid 1\ncu u w {any_of('1u', '16u', '100u')}\nrwu w u 10k\nrw w mid 10k\n"
            f"g4 mid t w mid {any_of(1, 10, 100)}\nrt t mid 1\nrto t o {out:g}\nco o {home} {slow / (slope * gain * 100 * 20 * out):.4g}\nrl o {home} {any_of('2k', '100k')}\n")


def circuit(seed):
    """The cards as a function of how the input is given, the input's first and last volts, and the run."""
    draw = random.Random(seed)
    kind, first = draw.choice(("follower", "inverter", "reference")), draw.uniform(0.05, 0.4)
    last = first if seed % 2 == 0 else first + draw.choice((-0.04, 0.001, 0.1))
    # Where all returns to the reference node its source carries what little is left of the amplifier's large currents, and `abstol` alone judges it; where it goes to ground, a load's current.
    home = draw.choice(("mid", "mid", "0"))
    around = {"follower": "vi p {home} {0}\nrf o n 1k\ncn n {home} 1f\n", "inverter": "vi s {home} {0}\nrs s n 10k\nrf o n 22k\nrp p {home} 1k\n",
              "reference": "vi s {home} {0}\nrs s q 1k\nib {home} q 100u\nd1 q {home} d\nrq q p 1k\n.model d d is=1e-14\nrf o n 10k\nrg n {home} 10k\n"}[kind].replace("{home}", home) + "rh mid 0 1t\n"
    return kind, around + amplifier(draw, home), first, last, RUNS[seed // 2 % 4]


def run(program, cards, is_ngspice=False):
    """Every point's volts by node, or nothing where it gives up; of an `.op` its one point."""
    with tempfile.TemporaryDirectory() as folder:
        with open(os.path.join(folder, "deck.cir"), "w") as file:
            file.write("at rest\n" + cards + ".end\n")
        command = [program, "-b", "-r", "out.raw", "deck.cir"] if is_ngspice else [program, "deck.cir", "out=out.raw", "format=ascii", "threads=1"]
        try:
            done = subprocess.run(command, cwd=folder, capture_output=True, text=True, timeout=60, env=os.environ | {"SPICE_ASCIIRAWFILE": "1"},
                                  preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_DATA, (2 << 30, 2 << 30)))
        except subprocess.TimeoutExpired:
            return None
        path = os.path.join(folder, "out.raw")
        if done.returncode or not os.path.exists(path) or re.search("NOT COMPLETE|abort|too small", done.stdout + done.stderr):
            return None
        text = open(path).read()
    head, body = text[:text.rindex("Values:")], text[text.rindex("Values:") + 7:].split()
    names = [name.lower() for name in re.findall(r"(?m)^\s+\d+\s+(\S+)\s+\S+\s*$", head[head.rindex("Variables:"):])]
    points = [body[at + 1:at + 1 + len(names)] for at in range(0, len(body) - len(names), len(names) + 1)]
    return {name: [float(point[k]) for point in points] for k, name in enumerate(names) if name.startswith("v(")}


def far(found, ends, nodes=None):
    """The furthest any node, or one of `nodes`, goes beyond its two operating points, in units, and which node by how many volts."""
    worst = (0, "", 0)
    for node, volts in found.items():
        if all(node in end for end in ends) and node in (nodes or found):
            low, high = sorted(end[node][-1] for end in ends)
            off = max(max(volts) - high, low - min(volts), 0)
            worst = max(worst, (off / (1e-3 * max(abs(low), abs(high)) + 1e-6), node, off))
    return worst


def main():
    programs = {who: os.environ[who] for who in ("OURS", "BEFORE", "NG") if who in os.environ}
    seeds = [*SOLVERS, *range(int(sys.argv[1]) if len(sys.argv) > 1 else 150)]

    def ask(seed):
        if seed in SOLVERS:
            kind, cards, first, last, (step, end) = "solver's", SOLVERS[seed][0], 0, 0, RUNS[SOLVERS[seed][1]]
        else:
            kind, cards, first, last, (step, end) = circuit(seed)
        given = lambda volts: cards.replace("{0}", str(volts))
        ends = [run(programs["BEFORE"], given(f"{volts:.6g}") + TIGHT + ".op\n") for volts in (first, last)]
        if None in ends:
            return kind, None
        moved = f"pwl(0 {first:.6g} {end / 2:g} {last:.6g} {end:g} {last:.6g})"
        found = {who: run(program, given(moved if first != last else f"{first:.6g}") + f".tran {step:g} {end:g}\n", who == "NG") for who, program in programs.items()}
        return kind + (", slow input" if first != last else ", nothing moves"), {who: volts and far(volts, ends, ("v(o)",) if first != last else None) for who, volts in found.items()}
    with ThreadPoolExecutor(4) as pool:
        told = list(pool.map(ask, seeds))
    faults, table = 0, collections.defaultdict(collections.Counter)
    for seed, (kind, said) in zip(seeds, told):
        if said is None:
            table[kind]["no operating point"] += 1
            continue
        ours, before = said["OURS"], said["BEFORE"]
        what = ("both give up" if before is None else "LOST") if ours is None else "gained" if before is None else \
            "FARTHER THAN MAIN" if ours[0] > max(10, 2 * before[0]) else "nearer than main" if before[0] > max(10, 2 * ours[0]) else "as main, near" if ours[0] <= 10 else "as main, far"
        if ours and ours[0] > 1000 and ours[2] > 0.1 and "nothing" in kind:
            what = "RUNS AWAY"
        table[kind][what] += 1
        if what.isupper():
            faults += 1
            print(f"FAULT {kind}, draw {seed}: " + "; ".join(f"{who} " + ("gives up" if off is None else f"off by {off[2]:.3g} V at {off[1]}, {off[0]:.3g} units") for who, off in said.items()))
    for kind, counts in sorted(table.items()):
        print(f"{kind}: " + ", ".join(f"{number} {what}" for what, number in counts.most_common()))
    for who in programs:
        offs = sorted(said[who][0] for _, said in told if said and said[who])
        print(f"{who:7} units off, the median {offs[len(offs) // 2]:.2g}, a tenth over {offs[len(offs) * 9 // 10]:.2g}, the most {offs[-1]:.2g}, {sum(off > 10 for off in offs)} of {len(offs)} over ten")
    print(f"{faults} faults in {len(seeds)} circuits")
    return faults > 0


if __name__ == "__main__":
    sys.exit(main())
