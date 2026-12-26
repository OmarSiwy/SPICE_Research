"""Does a time step ever take a point that is none? A saturating current has its zero at one voltage and then at another. The jump is inside the formula, so neither a breakpoint nor
a slope tells Newton of it, and beside the current stand terms far larger than itself: v / r of a small resistor, or C v / h of a series capacitor.
OURS=<circuit-spice> [BEFORE=<circuit-spice of main>] [NG=<ngspice 47>] falsesteps.py [word of a group or a case]     some three minutes for all
The groups: `held`, a pair of nodes that 1 gigaohm alone holds, joined by a resistor; `series`, by a capacitor; `ground`, a resistor and a capacitance to ground; `load`, a load on a
rail of 15 V that lets the current swing its node by no more than itself times the load, beside a supply of up to 100 kV that has nothing to do with it.
The truth: the current is next to nothing, so v(c) is the zero at every instant; to stop at a jump that no step can follow is right. With a capacitance to ground v(c) goes from the one
voltage to the other no faster than the current lets it and never leaves the two. False is what is off by more than a hundredth of the jump, 10 mV and twice reltol of the node's own voltage.
Exit 1: OURS has a false point, or does not end where BEFORE ends without one. On main 61622f92 the case `10u, 1p` of `ground` goes to 1,294 V between 1 and 3 V and is reported complete:
DECISIONS SC18 let a residual pass that is under 1e-12 of its row's gross terms, in a long step's last iteration, before that step was cut.
26 December 2026: 122 faults on that main. On strict-steps 62e66cbe, where every voltage must have stood still as well, 9: three runs that stop inside an edge of a femtosecond with
their last points 30 to 50 mV behind it, and six where main came over the jump by a false step of 20 mV on 15 V and the strict form stops, as ngspice does."""
import collections, os, re, resource, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
JUMPS = {  # what makes the event, the zero as a formula, its two voltages
    "1 to 3 V": ("pwl(0 0 {0:g} 1)", "(v(ra)>0.503?3:1)", 1, 3), "1 to 1.1 V": ("pwl(0 0 {0:g} 1)", "(v(ra)>0.503?1.1:1)", 1, 1.1), "1 to 100 V": ("pwl(0 0 {0:g} 1)", "(v(ra)>0.503?100:1)", 1, 100),
    "square by a sine": ("sin(0 1 {1:g})", "(v(ra)>0?3:1)", 1, 3), "steep comparator": ("pwl(0 0 {0:g} 1)", "(2+tanh(1e6*(v(ra)-0.503)))", 1, 3)}
SHAPES = {"atan": "1u*atan(100*(v(c)-{0}))", "tanh": "1u*tanh(100*(v(c)-{0}))", "atan, 1 mA": "1m*atan(100*(v(c)-{0}))"}
OHMS = "1 1m 100u 10u 1u 10n".split()


def cases():
    """Group, name, column of the table, cards, the run's length in seconds, the two voltages, whether v(c) is the zero at every instant."""
    def deck(jump, shape, joint, end, more="r1 b 0 1g\n.nodeset v(c)=1\n"):
        event, zero, low, high = JUMPS[jump]
        return f"vr ra 0 {event.format(end, 7 / end)}\nbw w 0 v={zero}\nb1 c 0 i={SHAPES[shape].format(zero)}\n{joint}{more}", end, low, high
    for jump in JUMPS:
        for shape in SHAPES:
            for ohms in OHMS:
                yield "held", f"{jump}, {shape}, {ohms}", ohms, *deck(jump, shape, f"rz b c {ohms}\n", 1), True
    for jump in ("1 to 3 V", "steep comparator"):
        for shape in ("atan", "atan, 1 mA"):
            for farads in ("1u", "4.7u", "22u"):
                for end in (1e-9, 1e-7, 1e-5):
                    yield "series", f"{jump}, {shape}, {farads}, {end:g} s", farads, *deck(jump, shape, f"cz b c {farads}\n", end), True
        for farads in ("1f", "1p", "1n"):
            for ohms in OHMS:
                yield "ground", f"{jump}, {ohms}, {farads}", ohms, *deck(jump, "atan", f"rz b c {ohms}\nc1 b 0 {farads}\n", 1), False
    for ohms in ("1u", "0.1u"):
        for beside in (15, 1000, 100_000):
            for swing in (1, 0.1, 0.01):
                low, high = 15 - swing / 2, 15 + swing / 2
                yield ("load", f"{swing:g} V beside {beside}, {ohms}", ohms, f"vr ra 0 pwl(0 0 1 1)\nbw w 0 v=(v(ra)>0.503?{high:g}:{low:g})\nvc cm 0 15\nvh hv 0 {beside}\nrh hv 0 1meg\n"
                       f"b1 c 0 i=1u*atan({1000 / swing:g}*(v(c)-(v(ra)>0.503?{high:g}:{low:g})))\nrz b c {ohms}\nr1 b cm {swing / 1e-6:g}\n.nodeset v(c)={low:g} v(b)={low:g}\n", 1, low, high, True)


def run(program, cards, end, is_ngspice):
    """How it ends (`ends`, `stops`, `long`), and the points: time, v(c), v(w)."""
    line = f"tran {end / 100:g} {end:g}"
    cards = "false steps\n" + cards + (f".options klu\n.control\nset numdgt=12\n{line}\nset wr_singlescale\nwrdata out.data v(c) v(w)\nquit\n.endc\n.end\n" if is_ngspice else f".{line}\n.end\n")
    with tempfile.TemporaryDirectory() as folder:
        with open(os.path.join(folder, "deck.cir"), "w") as file:
            file.write(cards)
        try:
            done = subprocess.run([program, *(["-b", "deck.cir"] if is_ngspice else ["deck.cir", "out=out.data", "threads=1"])], cwd=folder, capture_output=True, text=True, timeout=15,
                                  preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_DATA, (2 << 30, 2 << 30)))
        except subprocess.TimeoutExpired:
            return "long", []
        out = os.path.join(folder, "out.data")
        rows = [row.replace(",", " ").split() for row in open(out)] if os.path.exists(out) else []
    if is_ngspice:
        return "ends" if rows and "aborted" not in done.stdout + done.stderr else "stops", [tuple(map(float, row[:3])) for row in rows]
    at = [rows[0].index(name) for name in ("time", "v(c)", "v(w)")] if rows else []
    return "stops" if done.returncode else "ends", [tuple(float(row[k]) for k in at) for row in rows[1:]]


def judged(found, low, high, is_held):
    """The verdict in a word (`false` before all others), the number of false points, of all points, and the furthest one off."""
    how, points = found
    room = max(0.01 * (high - low) + 0.01, 2e-3 * max(abs(low), abs(high)))
    off = [(abs(volts - zero) if is_held else max(low - volts, volts - high), volts) for _, volts, zero in points]
    false = [one for one in off if one[0] > room]
    return "false" if false else how, len(false), len(points), max(false, default=(0, 0))[1]


def main():
    programs = {who: os.environ[who] for who in ("OURS", "BEFORE", "NG") if who in os.environ}
    decks = [case for case in cases() if " ".join(sys.argv[1:]) in case[0] + " " + case[1]]
    with ThreadPoolExecutor(4) as pool:
        found = list(pool.map(lambda case: {who: judged(run(program, case[3], case[4], who == "NG"), *case[5:]) for who, program in programs.items()}, decks))
    faults, table = 0, collections.defaultdict(collections.Counter)
    for (group, name, column, *_), said in zip(decks, found):
        for who, (what, *_) in said.items():
            table[group, who, column][what] += 1
        ours, before = said["OURS"][0], said.get("BEFORE", "-")[0]
        if ours == "false" or ours != "ends" == before:
            faults += 1
            print(f"FAULT {group}: {name}: " + "; ".join(f"{who} {what}" + (f", {false} of {points} points, to {worst:.6g} V" if false else "") for who, (what, false, points, worst) in said.items()))
    print("ends right / false / stops right / over 15 s")
    for group in dict.fromkeys(case[0] for case in decks):
        columns = list(dict.fromkeys(case[2] for case in decks if case[0] == group))
        print(f"{group:16}" + "".join(f"{column:>13}" for column in columns))
        for who in programs:
            print(f"  {who:14}" + "".join("{:>13}".format("/".join(str(table[group, who, column][what]) for what in ("ends", "false", "stops", "long"))) for column in columns))
    print(f"{faults} faults in {len(decks)} decks")
    return faults > 0


if __name__ == "__main__":
    assert judged(("ends", [(0, 1, 1), (1, 1294, 3)]), 1, 3, False) == ("false", 1, 2, 1294) and judged(("stops", [(0, 1, 1)]), 1, 3, True)[0] == "stops"
    sys.exit(main())
