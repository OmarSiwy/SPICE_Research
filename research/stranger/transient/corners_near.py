"""Short pulses where the clock of a run has most to do, each with its truth by hand: corners of two sources near each other, packets that must cancel, trains of thousands, a packet through a
line, a pulse at the very start, a spike on a slow sine or on an edge, one packet split among three sources. All but the coils end as a charge on 1 pF or 50 fF.
OURS=<circuit-spice> BEFORE=<circuit-spice of main> NG=<ngspice 47> corners_near.py [draws a kind, 40] [word of a kind]     some two minutes for all
Exit 1: OURS is wrong and says nothing where BEFORE is not, or is not right where BEFORE is.
The seeds are the numbers of the draws. 26 December 2026, 40 a kind, 400 runs: main 83e3d5e4 260 right, 134 wrong in silence, 6 give up; pulse-counted 2c1da77a 364 right, 21 in silence, 15
warned; ngspice 47 51 right. Of the 21 most are a source read one rounding past its corner, already up its edge, over the whole step before: a coil at 3.17 A for 1."""
import collections, math, os, random, sys
from concurrent.futures import ThreadPoolExecutor
import remembered as c
KINDS = ("two sources, corners near", "opposite packets that must cancel", "a train by PULSE", "a train by PULSE of volts into a coil", "a packet at the end of a line", "a pulse at the very start, uic", "a pulse that begins before zero ends, no uic",
         "a tiny pulse on a slow sine", "an edge and a spike at one corner", "three sources, one packet split among them")
pwl = lambda pts: "pwl(" + " ".join(f"{t:.17g} {v:.9g}" for t, v in pts) + ")"
box = lambda at, w, e, a: [(at, 0), (at + e, a), (at + w, a), (at + w + e, 0)]  # its area is a times w
def draw(kind, seed):
    """Cards, what is read, the truth, its scale, the run's end and print step, whether uic, and what it was."""
    r = random.Random(f"{kind} {seed}"); end = r.choice((1e-3, 1.0, 10.0, 50.0, 100.0)); points = r.choice((50, 200, 1000)); w = 10 ** r.uniform(-12, -9); e = w * r.choice((0.01, 0.1, 0.3)); at = r.uniform(0.1, 0.9) * end; a = 1e-12 / w
    cap = "c1 b 0 1p\nr1 b 0 1e18\n"; near = r.choice((0.0, 1e-15 * max(1, at), 0.1, 0.5, 1.0, 1.7, 20)); gap = near if 0 < near < 1e-12 else near * w; tell = f"width {w:.2g}, edge {e:.1g}, run {end:g} of {points}, gap {gap:.2g}"
    line = (end, end / points)
    if kind == KINDS[0]: return f"i1 0 b {pwl([(0, 0)] + box(at, w, e, a))}\ni2 0 b {pwl([(0, 0)] + box(at + gap, w * 1.3, e * 0.7, a))}\n" + cap, "v(b)", 2.3, 2.3, line, False, tell
    if kind == KINDS[1]: return f"i1 0 b {pwl([(0, 0)] + box(at, w, e, a))}\ni2 b 0 {pwl([(0, 0)] + box(at + gap, w, e, a))}\n" + cap, "v(b)", 0.0, 1.0, line, False, tell
    if kind == KINDS[2]:
        n = r.choice((100, 1000, 5000)); period = end / n; return f"i1 0 b pulse(0 {a / n:.9g} {0.3 * period:.17g} {e:.6g} {e:.6g} {w - e:.9g} {period:.17g})\n" + cap, "v(b)", 1.0, 1.0, line, False, tell + f", {n} pulses"
    if kind == KINDS[3]:
        n = r.choice((100, 1000, 5000)); period = end / n; return f"v1 s 0 pulse(0 1 {0.3 * period:.17g} {e:.6g} {e:.6g} {w - e:.9g} {period:.17g})\nl1 s 0 {w * n:.9g} ic=0\nr1 s 0 1e9\n", "i(l1)", 1.0, 1.0, line, True, tell + f", {n} pulses"
    if kind == KINDS[4]:
        delay = r.choice((0.01, 0.03, 0.05)) * end; return f"v1 s 0 {pwl([(0, 0)] + box(at, w, e, a * 100))}\nrs s x 50\nt1 x 0 y 0 z0=50 td={delay:g}\nrl y 0 50\ng1 0 b y 0 1m\n" + cap.replace("1p", "50f"), "v(b)", 1.0, 1.0, line, True, tell + f", delay {delay:.2g}"
    if kind == KINDS[5]: return f"i1 0 b {pwl([(0, a), (w, a), (w + e, 0)])}\n" + cap, "v(b)", 1 + e / w / 2, 1.0, line, True, tell
    if kind == KINDS[6]: return f"i1 0 b {pwl([(0, 0), (e, a), (w, a), (w + e, 0)])}\n" + cap, "v(b)", 1.0, 1.0, line, False, tell
    if kind == KINDS[7]: return f"i1 0 b {pwl([(0, 0)] + box(at, w, e, a))}\ni2 0 b sin(0 {1e-12 * math.pi * 3 / end:.9g} {3 / end:.9g})\n" + cap, "v(b)", 1.0, 1.0, line, False, tell
    if kind == KINDS[8]:
        up = 0.2e-12 / (end - at) if end > at else 0; return f"i1 0 b {pwl([(0, 0), (at, 0), (at + e, a), (at + w, a), (at + w + e, up), (end * 1.1, up)])}\n" + cap, "v(b)", 1.2, 1.2, line, False, tell
    parts = [r.uniform(0.2, 1) for _ in range(3)]
    sources = (pwl([(0, 0)] + box(at + k * (1 + 0.1 * (k > 1)) * gap, w * (1 + 0.1 * k), e, a * part / sum(parts) / (1 + 0.1 * k))) for k, part in enumerate(parts))
    return "".join(f"i{k} 0 b {source}\n" for k, source in enumerate(sources, 1)) + cap, "v(b)", 1.0, 1.0, line, False, tell


def one(j):
    kind, seed = j; cards, read, true, scale, (end, step), uic, tell = draw(kind, seed); given = ".ic v(b)=0\n" if uic and "v(b)" == read else ""; out = {}
    for who in c.P:
        v, warned = c.run(who, cards + given, f"{step:.9g} {end:.17g}" + (" uic" if uic else ""), read)
        out[who] = ("gives up" if v is None else "right" if abs(v - true) < 0.03 * scale else "wrong, told" if warned else "WRONG", v, warned[:60])
    return kind, seed, tell, true, out
if __name__ == "__main__":
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 40; jobs = [(k, s) for k in KINDS if " ".join(sys.argv[2:]) in k for s in range(n)]; t = collections.defaultdict(collections.Counter); by = collections.defaultdict(collections.Counter); faults = 0
    with ThreadPoolExecutor(4) as pool:
        for kind, seed, tell, true, out in pool.map(one, jobs):
            t[kind]["main {}, ours {}".format(out["BEFORE"][0], out["OURS"][0])] += 1
            for w, x in out.items(): by[w][x[0]] += 1
            ours, before = out["OURS"][0], out["BEFORE"][0]
            faults += ours == "WRONG" != before or ours != "right" == before
            if ours == "WRONG" or ours != "right" == before: print(f"{kind} {seed}, {tell}: right {true:.4g}; " + ", ".join(f"{w} {x[0]}" + (f" {x[1]:.4g}" if x[1] is not None else "") for w, x in out.items()), flush=True)
    for k, x in t.items(): print(f"{k}: " + "; ".join(f"{v} {q}" for q, v in x.most_common()))
    for w in c.P: print(w, dict(by[w]))
    print(f"{faults} faults")
    sys.exit(faults > 0)
