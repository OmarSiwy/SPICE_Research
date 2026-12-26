"""Switches by name: clamps alone and several, latches, calls with m=, `on`, .nodeset, a .step over the band and analyses in any order.
OURS=<circuit-spice> named.py     exit 1 on a fault. The judge of each point is rest.py's; a call is held against the same circuit written flat,
a value of a .step and an analysis in a row of others against a deck of its own.
decks/: 0 to 3, 5 and 6 are points no switch can rest in, given without a word by 3ae85852; 4 is the `on` that a run with uic makes the rest forget."""
import sys
import rest
from rest import ANALYSES, apart, deck, judge, run
SM = ".model sm sw(vt=0.3 vh=0.2 ron=50 roff=1e9)\n"
WM = ".model wm csw(it=5m ih=4m ron=50 roff=1e9)\n"
FED = "v1 s 0 dc {} ac 1\nr1 s n 300\nc1 n 0 10n\n"
CLAMP = FED + "vr r 0 15\ns1 n r n r sm\n" + SM
OUTSIDE = "v1 s 0 dc 5 ac 1\nr1 s n 1k\nvc c 0 {}\ns1 n 0 c 0 sm{}\nc1 n 0 1n\n" + SM
LATCH = "v1 s 0 dc 5 ac 1\nr1 s q 2k\nr2 s p 2k\ns1 q 0 p 0 sm\ns2 p 0 q 0 sm\nc1 q 0 1n\nc2 p 0 1n\n.model sm sw(vt=2.5 vh=1 ron=100 roff=1e9)\n"
BOTH = "v1 s 0 dc 0.4 ac 1\nr1 s n 1k\ns1 s n n 0 sm{}\nr2 n 0 1.5k\nc1 n 0 1n\n.model sm sw(vt=0.25 vh=0.1 ron=10 roff=1e9)\n"
RAIL = FED.format(18) + "vr r 0 15\ns1 n r n r sm\n"
# name: cards, node, what stands before the analysis, and which switches must be closed where more than one point is right
POINTS = {
    "clamp, closed inside its band": (CLAMP.format(18), "n", "", (1,)),
    "clamp, above": (CLAMP.format(40), "n", "", (1,)),
    "clamp, below": (CLAMP.format(14), "n", "", (0,)),
    "clamp, open inside its band": (CLAMP.format(15.3), "n", "", (0,)),
    "clamp with a diode and a transistor": (CLAMP.format(18) + "d1 n x dm\nr5 x 0 10k\nq1 y n z qm\nr6 s y 1k\nr7 z 0 5k\n.model dm d is=1e-14\n.model qm npn\n", "n", "", (1,)),
    "clamp beside a MOS1": (CLAMP.format(18) + "m1 d n 0 0 nm w=10u l=1u\nr7 s d 10k\n.model nm nmos level=1 vto=1 kp=50u tox=20n cgso=1n cgdo=1n\n", "n", "", (1,)),
    "two on one rail": (RAIL + "s2 n r n r sm\n" + SM, "n", "", None),
    "two nodes, two clamps": (RAIL + "r2 s p 400\nr3 n p 1k\ns2 p r p r sm\nc2 p 0 2n\n" + SM, "n", "", (1, 1)),
    "upper and lower": (RAIL + "v2 t 0 -18\nr2 t p 300\nr3 n p 10k\nvq q 0 -15\ns2 q p q p sm\nc2 p 0 2n\n" + SM, "n", "", (1, 1)),
    "one opens another": (RAIL + "r5 s m 1k\nr6 m 0 1k\nvb b 0 15.2\ns2 m 0 b n sm\n" + SM, "m", "", (1, 0)),
    "one closes another": (RAIL + "r5 s m 1k\nr6 m 0 1k\nvb b 0 14.9\ns2 m 0 n b sm\n" + SM, "m", "", (1, 1)),
    "a chain of three": (RAIL + "r5 s m 300\ns2 m r m r sm\nr6 s k 300\ns3 k r k r sm\nr7 n m 2k\nr8 m k 2k\n" + SM, "n", "", (1, 1, 1)),
    "from outside, in the band": (OUTSIDE.format(0.4, ""), "n", "", (0,)),
    "from outside, in the band, on": (OUTSIDE.format(0.4, " on"), "n", "", (1,)),
    "from outside, below, on": (OUTSIDE.format(0, " on"), "n", "", (0,)),
    "from outside, above, off": (OUTSIDE.format(2, " off"), "n", "", (1,)),
    "W, in the band": ("v1 s 0 dc 5 ac 1\nr1 s n 1k\ni2 0 c 6m\nvm c 0 0\nw1 n 0 vm wm\nc1 n 0 1n\n" + WM, "n", "", (0,)),
    "W, above": ("v1 s 0 dc 5 ac 1\nr1 s n 1k\ni2 0 c 20m\nvm c 0 0\nw1 n 0 vm wm\nc1 n 0 1n\n" + WM, "n", "", (1,)),
    "both are right": (BOTH.format(""), "n", "", (0,)),
    "both are right, on": (BOTH.format(" on"), "n", "", (1,)),
    "both are right, .nodeset above": (BOTH.format(""), "n", ".nodeset v(n)=0.39\n", (1,)),
    "both are right, .nodeset below": (BOTH.format(""), "n", ".nodeset v(n)=0\n", (0,)),
    "latch, set": (LATCH, "q", ".nodeset v(q)=5 v(p)=0.2\n", (0, 1)),
    "latch, set the other way": (LATCH, "q", ".nodeset v(q)=0.2 v(p)=5\n", (1, 0)),
    "latch, not set": (LATCH, "q", "", None),
    "vh below zero": (RAIL.replace("dc 18", "dc 15.2") + SM.replace("vh=0.2", "vh=-0.2"), "n", "", None),
    "the guide's own relaxation, no rest": ("v1 in 0 dc 5 ac 1\nr1 in c 1k\nc1 c 0 1n\ns1 c 0 c 0 sm\n.model sm sw(vt=2.5 vh=1 ron=10)\n", "c", "", None),
}
CALL = ".subckt cl a r\ns1 a r a r sm\nr9 a 0 1meg\n" + SM + ".ends\n.subckt deep a r\nx1 a r cl\n.ends\n"
FLAT = FED + "vr r 0 15\nrs n r {}\nr9 n 0 {}\n"
CALLS = {
    "a call": (FED.format(18) + "vr r 0 15\nx1 n r cl\n", FLAT.format(18, 50, "1meg")),
    "a call, m=2": (FED.format(18) + "vr r 0 15\nx1 n r cl m=2\n", FLAT.format(18, 25, "500k")),
    "two deep, m=3": (FED.format(21) + "vr r 0 15\nx1 n r deep m=3\n", FLAT.format(21, "{50/3}", "{1meg/3}")),
    "m=2 on the switch": (FED.format(18) + "vr r 0 15\nr9 n 0 1meg\ns1 n r n r sm m=2\n" + SM, FLAT.format(18, 25, "1meg")),
}
OP, AC, TF, NO, SE, PZ, TR = ".op", ".ac lin 1 1k 1k", ".tf v(n) v1", ".noise v(n) v1 lin 1 1k 1k", ".sens v(n)", ".pz v(n) v1", ".tran 1u 200u"
STEPS = {
    "clamp, up": (CLAMP.format("{v}"), (14, 15.2, 15.6, 18, 25)),
    "clamp, down": (CLAMP.format("{v}"), (25, 18, 15.6, 15.2, 14)),
    "clamp, to and fro": (CLAMP.format("{v}"), (14, 25, 15.2, 25, 15.2, 14, 18)),
    "from outside, to and fro": (OUTSIDE.format("{v}", ""), (1, 0.3, 0, 0.3, 1, 0.3)),
    "from outside, to and fro, on": (OUTSIDE.format("{v}", " on"), (0, 0.3, 1, 0.3, 0, 0.3)),
}
TURNED = {"closed by the run": OUTSIDE.format("dc 0.3 pulse(0.3 2 10u 1u 1u 50u 1)", ""), "opened by the run": OUTSIDE.format("dc 0.3 pulse(0.3 -2 10u 1u 1u 50u 1)", " on"), "a clamp": CLAMP.format(18)}
ORDERS = ([TR, AC], [AC, TR, AC], [TR, TF, NO, SE, PZ], [TR, OP, TR], [AC, TF, NO, SE, PZ, OP, TR], [TR + " uic", AC, OP, TR])
faults = 0


def tell(name, wrong):
    global faults
    faults += bool(wrong)
    print(f"{'FAULT' if wrong else 'ok   '}  {name}{': ' + '; '.join(wrong)[:260] if wrong else ''}")


def points():
    for name, (cards, node, extra, wanted) in POINTS.items():
        verdict, words, closed, _ = judge(cards, node, extra)
        none_there = "no rest" in name
        wrong = [f"{verdict} {words}"] if verdict in ("false", "analysis") else ["no point found"] if verdict == "none" and wanted else []
        if verdict == "right" and (none_there or wanted and closed != wanted): wrong.append(f"rests {closed} for {wanted}")
        tell(name, wrong)


def calls():
    shared = lambda plot: {k: v for k, v in plot.items() if k == "#" or k.startswith(("v(", "onoise_spec", "inoise_spec", "transfer", "output_imp", "v1"))}
    for name, (cards, flat) in CALLS.items():
        wrong = []
        for kind, card in ANALYSES.items():
            ours, truth = (run(deck(c, card.format(o="n"))) for c in (CALL + cards, flat))
            if ours[0] != 0 or not ours[2]: wrong.append(f"{kind} stops")
            elif kind == "pz": wrong += ["pz"] if len(rest.roots(ours[2])) != len(rest.roots(truth[2])) or not all(rest.near(a, b, 1e-5, 1e-3) for a, b in zip(rest.roots(ours[2]), rest.roots(truth[2]))) else []
            elif w := apart(shared(ours[2][0][1]), shared(truth[2][0][1]), 1e-5, 1e-9): wrong.append(f"{kind} {w}")
        tell(name, wrong)


def steps():
    for name, (cards, values) in STEPS.items():
        for card in (OP, AC, TF, NO, TR):
            many = run(deck(f".param v={values[0]}\n" + cards, f".step param v list {' '.join(map(str, values))}\n{card}"))[2]
            alone = [p for v in values for p in run(deck(f".param v={v}\n" + cards, card))[2]]
            each = len(alone) // len(values) or 1
            tell(f"{name}, {card.split()[0]}", [f"{len(many)} plots for {len(alone)}"] if len(many) != len(alone) else [f"at {values[i // each]}: {w}" for i, (a, b) in enumerate(zip(many, alone)) if (w := apart(a[1], b[1], 1e-6, 1e-9))])


def orders():
    for name, cards in TURNED.items():
        for row in ORDERS:
            many, i, wrong = run(deck(cards, "\n".join(row)))[2], 0, []
            for card in row:
                for alone in run(deck(cards, card))[2]:
                    if i >= len(many) or repr(many[i]) != repr(alone): wrong.append(f"{card.split()[0]} is not as alone")
                    i += 1
            tell(f"{name}: " + ", ".join(c.split()[0] + (" uic" if "uic" in c else "") for c in row), wrong)


if __name__ == "__main__":
    if not rest.OURS: sys.exit(__doc__)
    points(), calls(), steps(), orders()
    print(f"{faults} faults")
    sys.exit(faults > 0)
