"""Latches started by .ic under uic: do they end in the state that was asked for? Each circuit in both of its states, at print steps of 1 ps to 1 ms, each run 50 of them long.
OURS=<circuit-spice> NG=<ngspice 47> [BEFORE=<circuit-spice of main>] states.py [word of a circuit's name]
A first step that is long against the cell's own time has several solutions, and the charges no longer choose; so what is tried there may flip the cell and say nothing.
Exit 1: ngspice or BEFORE ends as asked and ours in the other state or between the two, or BEFORE completes and ours gives up. KNOWN is what main has too.
The last three circuits are the sharp ones of `latches.py`: without them a form that flipped cells from 100 ns on passed all 320 runs.
States: as asked, other, between (within the supplies and near neither), none (gives up, or volts outside of the supplies: ngspice ends at 1e14 V now and then)."""
import collections, os, resource, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
STEPS = "1p 10p 100p 1n 10n 100n 1u 10u 100u 1m".split()
KNOWN = {("latch of diodes and transistors", 2, "1n")}
BJT = ".model qn npn is=1e-15 bf=100 br=2 rb=50 rc=5 cje=1p cjc=0.5p tf=0.3n tr=10n\n.model qp pnp is=1e-15 bf=50 br=2 rb=50 rc=5 cje=1p cjc=0.5p tf=0.3n tr=10n\n"
FLIP = BJT + "vcc vcc 0 {0}\nr1 vcc a 1k\nr2 vcc b 1k\nr3 a gb 10k\nr4 b ga 10k\nq1 a ga 0 qn\nq2 b gb 0 qn\n"
OLD = "".join(f".model {n} {n[0]}mos level=1 vto={v} kp={k} lambda=0.05 gamma=0.4 phi=0.8 tox=4n cgso=0.3n cgdo=0.3n cj=1m cjsw=0.2n\n" for n, v, k in (("nch", 0.45, "200u"), ("pch", -0.45, "80u")))
NEW = "".join(f".model {n} {n[0]}mos level=14 version=4.8.2 toxe=2n vth0={v}\n" for n, v in (("nch", 0.4), ("pch", -0.4)))
LEVEL3 = "".join(f".model {n} {n[0]}mos level=3 vto={v} kp={k} gamma=0.4 phi=0.8 tox=8n theta=0.1 vmax=1e5 cgso=0.3n cgdo=0.3n cj=1m cjsw=0.2n\n" for n, v, k in (("nch", 0.45, "200u"), ("pch", -0.45, "80u")))
BSIM3 = "".join(f".model {n} {n[0]}mos level=8 version=3.3.0 tox=4n vth0={v}\n" for n, v in (("nch", 0.4), ("pch", -0.4)))
CELL = "vdd vdd 0 {0}\nmp1 a b vdd vdd pch w=1u l=0.18u\nmn1 a b 0 0 nch w=2u l=0.18u\nmp2 b a vdd vdd pch w=1u l=0.18u\nmn2 b a 0 0 nch w=2u l=0.18u\n"
LOADS, RISES = "ca a 0 1f\ncb b 0 1f\n", "pulse(0 {0} 0 1n 1n 1 2)"
THYRISTOR = BJT + "v1 s 0 20\nr1 s a 1k\nq1 g2 g 0 qn\nq2 g g2 a qp\nrg g 0 1k\nrh g2 a 1k\n"
TWO, HIGH, LOW = ("v(a)=0.1 v(b)=5", "v(a)=5 v(b)=0.1"), ("v(a)=1.8 v(b)=0", "v(a)=0 v(b)=1.8"), ("v(a)=1.8", "v(b)=1.8")
# name: its cards, what `.ic` says for either state, where node a stands in either, the largest supply
CIRCUITS = {
    "flip-flop": (FLIP.format(5), TWO, (0.08, 4.6), 5),
    "flip-flop, bases too": (FLIP.format(5), ("v(a)=0.1 v(b)=4.5 v(ga)=0.75 v(gb)=0.1", "v(a)=4.5 v(b)=0.1 v(ga)=0.1 v(gb)=0.75"), (0.08, 4.6), 5),
    "flip-flop, supply too": (FLIP.format(5), tuple("v(vcc)=5 " + ic for ic in TWO), (0.08, 4.6), 5),
    "flip-flop, supply rises": (FLIP.format(RISES.format(5)), TWO, (0.08, 4.6), 5),
    "flip-flop, 1 nF loads": (FLIP.format(5) + "ca a 0 1n\ncb b 0 1n\n", TWO, (0.08, 4.6), 5),
    "flip-flop, bases at 5 V": (FLIP.format(5), ("v(a)=0 v(b)=5 v(ga)=5 v(gb)=0", "v(a)=5 v(b)=0 v(ga)=0 v(gb)=5"), (0.08, 4.6), 5),
    "SRAM cell, MOS1": (OLD + CELL.format(1.8) + LOADS, HIGH, (1.8, 0), 1.8),
    "SRAM cell, MOS1, supply too": (OLD + CELL.format(1.8) + LOADS, tuple("v(vdd)=1.8 " + ic for ic in HIGH), (1.8, 0), 1.8),
    "SRAM cell, MOS1, supply rises": (OLD + CELL.format(RISES.format(1.8)) + LOADS, HIGH, (1.8, 0), 1.8),
    "SRAM cell, BSIM4": (NEW + CELL.format(1.8), HIGH, (1.8, 0), 1.8),
    "SRAM cell, BSIM4, supply rises": (NEW + CELL.format(RISES.format(1.8)), HIGH, (1.8, 0), 1.8),
    "SRAM cell, BSIM4, one node": (NEW + CELL.format(1.8), LOW, (1.8, 0), 1.8),
    "thyristor": (THYRISTOR, ("v(a)=1 v(g)=0.75 v(g2)=0.25", "v(a)=20 v(g2)=20"), (1.28, 20), 20),
    "Schmitt trigger": (BJT + "vcc vcc 0 5\nvi i 0 1.6\nr1 vcc x 4.7k\nr2 vcc a 1k\nr3 x y 10k\nr4 y 0 20k\nre e 0 200\nri i z 100\nq1 x z e qn\nq2 a y e qn\n",
                        ("v(a)=1.6 v(x)=4 v(y)=1.6 v(e)=0.85", "v(a)=5 v(x)=1.1 v(y)=0.7 v(e)=0.85"), (1.6, 5), 5),
    "tunnel diode": ("v1 s 0 0.6\nr1 s a 300\nb1 a 0 i=1m*v(a)/0.065*exp(1-v(a)/0.065)+1e-12*(exp(v(a)/0.026)-1)\nc1 a 0 1p\n", ("v(a)=0.04", "v(a)=0.45"), (0.04, 0.45), 0.6),
    "latch of diodes and transistors": (BJT + ".model d1 d is=1e-14 cjo=1p tt=5n\nvcc vcc 0 5\nr1 vcc a 2k\nr2 vcc b 2k\nd1 a c1 d1\nd2 b c2 d1\nr3 a gb 20k\nr4 b ga 20k\nq1 c1 ga 0 qn\nq2 c2 gb 0 qn\n",
                                        ("v(a)=0.9 v(b)=5", "v(a)=5 v(b)=0.9"), (0.74, 4.1), 5),
    "SRAM cell, MOS1, given 0.1 V apart": (OLD + CELL.format(1.8) + LOADS, ("v(a)=0.95 v(b)=0.85", "v(a)=0.85 v(b)=0.95"), (1.8, 0), 1.8),
    "SRAM cell, MOS1, unequal halves": (OLD + "vdd vdd 0 1.8\nmp1 a b vdd vdd pch w=1u l=0.18u\nmn1 a b 0 0 nch w=6u l=0.18u\nmp2 b a vdd vdd pch w=3u l=0.18u\nmn2 b a 0 0 nch w=0.5u l=0.18u\nca a 0 1f\ncb b 0 20f\n",
                                        HIGH, (1.8, 0), 1.8),
    "SRAM cell, BSIM3, read": (BSIM3 + CELL.format(1.8) + "vw w 0 1.8\nmx1 p w a 0 nch w=1u l=0.18u\nmx2 q w b 0 nch w=1u l=0.18u\ncp p 0 50f\ncq q 0 50f\n", tuple(ic + " v(p)=1.8 v(q)=1.8" for ic in HIGH), (1.8, 0), 1.8),
}


def wave(program, cards, is_ngspice, line):
    """The times and node a of a transient under uic, or nothing where it gives up."""
    if is_ngspice:
        cards += f".options klu\n.control\ntran {line} uic\nset wr_singlescale\nwrdata out.data v(a)\nquit\n.endc\n.end\n"
    else:
        cards += f".tran {line} uic\n.print tran v(a)\n.end\n"
    with tempfile.TemporaryDirectory() as folder:
        with open(os.path.join(folder, "deck.cir"), "w") as file:
            file.write(cards)
        try:
            done = subprocess.run([program, *(["-b", "deck.cir"] if is_ngspice else ["deck.cir", "out=out.data", "threads=1"])], cwd=folder, capture_output=True, timeout=20,
                                  preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_DATA, (2 << 30, 2 << 30)))  # a run without an end holds what it is given
        except subprocess.TimeoutExpired:
            return None
        out = os.path.join(folder, "out.data")
        rows = [row.replace(",", " ").split() for row in open(out).read().split("\n") if row.strip()] if os.path.exists(out) else []
    if is_ngspice:
        return ([float(row[0]) for row in rows], [float(row[1]) for row in rows]) if rows else None
    if len(rows) < 2 or done.returncode:
        return None
    at = rows[0].index("v(a)")
    return [float(row[0]) for row in rows[1:]], [float(row[at]) for row in rows[1:]]


def last(program, cards, is_ngspice, step):
    """Node a at the end of 50 print steps, or nothing."""
    found = wave(program, cards, is_ngspice, f"{step} {int(step[:-1]) * 50}{step[-1]}")
    return found and found[1][-1]


def state(volts, asked, other, supply):
    if volts is None or not -0.2 * supply - 0.7 < volts < 1.2 * supply + 0.7:
        return "none"
    near = 0.35 * abs(asked - other)
    return "asked" if abs(volts - asked) < near else "other" if abs(volts - other) < near else "between"


def main():
    programs = {name: os.environ[name] for name in ("OURS", "BEFORE", "NG") if name in os.environ}
    runs = [(name, which, step) for name in CIRCUITS if " ".join(sys.argv[1:]) in name for which in (0, 1) for step in STEPS]
    def ask(run):
        name, which, step = run
        cards, given, levels, supply = CIRCUITS[name]
        volts = {who: last(program, f"{name}\n{cards}.ic {given[which]}\n", who == "NG", step) for who, program in programs.items()}
        return {who: state(v, levels[which], levels[1 - which], supply) for who, v in volts.items()}
    with ThreadPoolExecutor(4) as pool:
        found = dict(zip(runs, pool.map(ask, runs)))
    faults, alike, rows = 0, 0, collections.defaultdict(list)
    for (name, which, step), ends in found.items():
        lost = "asked" in (ends.get("NG"), ends.get("BEFORE")) and ends["OURS"] in ("other", "between") or ends.get("BEFORE", "none") != "none" and ends["OURS"] == "none"
        lost = lost and (name, which + 1, step) not in KNOWN
        faults += lost
        alike += not lost and ends["OURS"] in ("other", "between")
        if set(ends.values()) != {"asked"}:
            rows[name, which + 1, *ends.values(), "FAULT" if lost else ""].append(step)
    print(f"{'circuit':34}state " + "".join(f"{who:9}" for who in programs))
    for (name, which, *ends, fault), steps in rows.items():
        print(f"{name:34}{which:<6}" + "".join(f"{end:9}" for end in ends) + " ".join(steps) + (f"  {fault}" if fault else ""))
    for who in programs:
        print(who, dict(collections.Counter(ends[who] for ends in found.values())))
    print(f"{faults} faults in {len(found)} runs; {alike} more do not end as asked, and nor does main or ngspice: which of them are wrong, latches.py asks of its own circuits")
    return faults > 0


if __name__ == "__main__":
    assert [state(v, 1.8, 0, 1.8) for v in (1.79, 0.01, 0.73, 3e14, None)] == ["asked", "other", "between", "none", "none"]
    sys.exit(main())
