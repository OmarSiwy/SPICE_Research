"""A PULSE at its edges, drawn, the truth by hand: the charge it brings to 1 pF. Periods hardly longer than the pulse, triangles without a pause, a rise or a fall of zero (the print step, by the
manual), up to 100,000 periods, two pulses with corners a rounding apart, a run that ends inside a pulse, a pulse from time zero, a delay beyond the end, a sawtooth.
OURS=<circuit-spice> BEFORE=<circuit-spice of main> NG=<ngspice 47> pulse_edges.py [draws a kind, 40]     some three minutes
Exit 1: OURS is wrong and says nothing where BEFORE is not, or is not right where BEFORE is.
26 December 2026, 440 draws: main 84460370 and corner-value fefbcfb1 have all right, ngspice 47 252. So it says whether something broke, not whether something was mended."""
import collections, math, os, random, sys
from concurrent.futures import ThreadPoolExecutor
import remembered as c
KINDS = ("period hardly longer", "triangles back to back", "rise zero", "fall zero", "both zero", "many periods", "two a rounding apart", "ends in the middle of a pulse", "begins at zero, no uic", "delay beyond the end", "a sawtooth of long rise")
def area(t, td, tr, w, tf, per):
    """The integral of a pulse of height 1 from 0 to t."""
    if t <= td: return 0.0
    x = t - td; n = math.floor(x / per); y = x - n * per; one = tr / 2 + w + tf / 2
    def part(y):
        a = min(y, tr) ** 2 / (2 * tr) if tr else 0; b = min(max(y - tr, 0), w); z = min(max(y - tr - w, 0), tf); return a + b + (z - z * z / (2 * tf) if tf else 0)
    return n * one + part(y)
def draw(kind, seed):
    r = random.Random(f"edges {kind} {seed}"); end = r.choice((1e-3, 0.7, 1.0, 13.0, 60.0)); points = r.choice((50, 200, 1000)); step = end / points; n = r.choice((3, 17, 100, 1000)); per = end / (n + r.choice((0.5, 0.25, 0.37))); td = r.choice((0.0, 0.3 * per, 1.7 * per)); tr, tf = (per * 10 ** r.uniform(-9, -1) for _ in "ab"); w = per * 10 ** r.uniform(-6, -0.5)
    if kind == KINDS[0]: w = per * (1 - 10 ** r.uniform(-9, -3)) - tr - tf
    if kind == KINDS[1]: tr = per * r.uniform(.2, .8); tf = per - tr; w = 0.0
    if kind == KINDS[2]: tr = 0.0
    if kind == KINDS[3]: tf = 0.0
    if kind == KINDS[4]: tr = tf = 0.0
    if kind == KINDS[5]: n = r.choice((20000, 100000)); per = end / (n + .37); td = r.choice((0, .3 * per)); tr = tf = per * r.choice((1e-3, 1e-2, .1)); w = per * r.choice((.1, .3))
    if kind == KINDS[7]: td = end - per * (n - 1) - tr - w * r.uniform(.1, .9)
    if kind == KINDS[8]: td = 0.0
    if kind == KINDS[9]: td = end * 1.5
    if kind == KINDS[10]: tr = per * .9; tf = per * 10 ** r.uniform(-9, -3); w = 0.0
    # the manual: a rise or fall of zero is the print step; such a draw needs a period that has room for it
    rise, fall = tr or step, tf or step
    if kind in KINDS[2:5]: per = max(per, 8 * step); w = min(w, per / 4); tr, tf = (tr and min(tr, per / 8)), (tf and min(tf, per / 8)); rise, fall = tr or step, tf or step
    q = area(end, td, rise, w, fall, per)
    if kind == KINDS[9]: q = 0.0
    amps = 1e-12 / (q or end); card = lambda name, a, shift=0.0: f"{name} 0 b pulse(0 {a:.17g} {td + shift:.17g} {tr:.17g} {tf:.17g} {w:.17g} {per:.17g})\n"
    cards = card("i1", amps)
    if kind == KINDS[6]: cards += card("i2", -amps / 2, math.ulp(td + per) * r.choice((1, 2, 5)))
    true = 0.0 if kind == KINDS[9] else 0.5 if kind == KINDS[6] else 1.0
    return cards + "c1 b 0 1p\nr1 b 0 1e18\n", true, f"{step:.17g} {end:.17g}", f"td {td:.3g} tr {tr:.3g} tf {tf:.3g} pw {w:.6g} per {per:.6g}, {points} points of {end:g}"
def one(j):
    kind, seed = j; cards, true, line, tell = draw(kind, seed); out = {}
    for who in c.P:
        v, warned = c.run(who, cards, line, "v(b)"); out[who] = ("gives up" if v is None else "right" if abs(v - true) < 0.02 else "wrong, told" if warned else "WRONG", v)
    return kind, seed, tell, true, out
if __name__ == "__main__":
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 40; faults = 0; t = collections.defaultdict(collections.Counter); by = collections.defaultdict(collections.Counter)
    with ThreadPoolExecutor(5) as pool:
        for kind, seed, tell, true, out in pool.map(one, [(k, s) for k in KINDS for s in range(n)]):
            t[kind]["main {}, ours {}, ngspice {}".format(*(out[w][0] for w in ("BEFORE", "OURS", "NG")))] += 1
            for w, x in out.items(): by[w][x[0]] += 1
            ours, before = out["OURS"][0], out["BEFORE"][0]; faults += ours == "WRONG" != before or ours != "right" == before
            if ours != "right": print(f"{kind} {seed}, {tell}: right {true:g}; " + ", ".join(f"{w} {x[0]}" + (f" {x[1]:.5g}" if x[1] is not None else "") for w, x in out.items()), flush=True)
    for k, x in t.items(): print(f"{k}: " + "; ".join(f"{v} {q}" for q, v in x.most_common()))
    for w, x in by.items(): print(w, dict(x))
    print(f"{faults} faults")
    sys.exit(faults > 0)
