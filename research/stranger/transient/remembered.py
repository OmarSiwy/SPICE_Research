"""Bursts of 1 ps to 1 ns in runs of 1 ms to 100 s, on circuits that only remember: cells, latches, a peak detector, samplers, a coil, an integrator. Is every pulse counted?
OURS=<circuit-spice> BEFORE=<circuit-spice of main> NG=<ngspice 47> remembered.py [draws, 400] [word of a circuit]     some six minutes for all
The truth: the pause between two pulses is nothing to such a circuit, so the same pulses packed 20 ns apart, in a run of nanoseconds in fine steps, leave the same state. BEFORE and ngspice both
run it and have to agree. A draw whose end moves by over a tenth of the scale with widths a tenth more or less stands on an edge and is not judged.
Exit 1: OURS is wrong and says nothing where BEFORE is not, or is not right where BEFORE is.
The seeds are the numbers of the draws. 26 December 2026, 400 draws, 364 judged: main 83e3d5e4 291 right, 43 wrong in silence, 30 give up; pulse-counted 2c1da77a 353 right, 1 in silence,
3 warned, 7 give up, two of them right on main; ngspice 47 139 right and 224 wrong."""
import collections, os, random, re, resource, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from states import BJT, NEW, OLD
P = {who: os.environ.get(who, "") for who in ("OURS", "BEFORE", "NG")}
CELL = "vdd vdd 0 1.8\nmp1 a b vdd vdd pch w=1u l=0.18u\nmn1 a b 0 0 nch w=2u l=0.18u\nmp2 b a vdd vdd pch w=1u l=0.18u\nmn2 b a 0 0 nch w=2u l=0.18u\nca a 0 1f\ncb b 0 1f\n"
# What leaks empties a femtofarad in seconds: no reverse current to speak of, and gmin down as well
DIODE = ".options gmin=1e-20\n.model dd d is=1e-19 cjo=0.05p\n"
GATE = ".model sg sw vt=0.9 vh=0.2 ron=1k roff=1e18\n"
# cards; the pulsed sources as (name and nodes, low, high); what is read; its scale; how many pulses at most; what is given at the start
CIRCUITS = {
    "a cell written by its word line, BSIM4": (NEW + CELL + "vl l 0 0\nvh h 0 1.8\nmx1 l w a 0 nch w=2u l=0.18u\nmx2 h w b 0 nch w=2u l=0.18u\n", (("vw w 0", 0, 1.8),), "v(a)", 1.8, 1, "v(a)=1.8 v(b)=0"),
    "a cell written by its word line, MOS1": (OLD + CELL + "vl l 0 0\nvh h 0 1.8\nmx1 l w a 0 nch w=2u l=0.18u\nmx2 h w b 0 nch w=2u l=0.18u\n", (("vw w 0", 0, 1.8),), "v(a)", 1.8, 1, "v(a)=1.8 v(b)=0"),
    "a cell pulled by two gates, the last one wins": (NEW + CELL + "ms a s 0 0 nch w=6u l=0.18u\nmr b r 0 0 nch w=6u l=0.18u\n", (("vs s 0", 0, 1.8), ("vr r 0", 0, 1.8)), "v(a)", 1.8, 2, "v(a)=1.8 v(b)=0"),
    "peak detector": (DIODE + "d1 s p dd\nc1 p 0 0.2p\nr1 p 0 1e18\n", (("vs s 0", 0, 3),), "v(p)", 3, 6, "v(p)=0"),
    "flux of a coil": ("l1 s 0 1n ic=0\nr1 s q 1e9\nr2 q 0 1e9\n", (("vs s 0", 0, 1),), "i(l1)", 0.5, 8, "v(q)=0"),
    "sampler behind a switch": (GATE + "vi i 0 0.7\nrs i j 200\ns1 j h g 0 sg\nc1 h 0 50f\nr1 h 0 1e18\n", (("vg g 0", 0, 1.8),), "v(h)", 0.7, 3, "v(h)=0"),
    "sampler, one filled and one emptied": (GATE + "vi i 0 0.7\nrs i j 200\ns1 j h g 0 sg\ns2 h 0 e 0 sg\nc1 h 0 50f\nr1 h 0 1e18\n", (("vg g 0", 0, 1.8), ("ve e 0", 0, 1.8)), "v(h)", 0.7, 2, "v(h)=0"),
    "integrator round a gain": ("cf n o 1p\nrf n o 1e18\ne1 o 0 0 n 1e5\n", (("ii 0 n", 0, 1e-3),), "v(o)", 1, 8, "v(n)=0 v(o)=0"),
    "bipolar flip-flop set through a diode": (BJT.replace("tf=0.3n tr=10n", "tf=5p tr=50p").replace("cje=1p cjc=0.5p", "cje=20f cjc=10f") + DIODE + "vcc vcc 0 3\nr1 vcc a 1k\nr2 vcc b 1k\nr3 a gb 5k\nr4 b ga 5k\nq1 a ga 0 qn\nq2 b gb 0 qn\nd1 s ga dd\n",
                                              (("vs s 0", 0, 3),), "v(a)", 2.5, 1, "v(a)=2.6 v(b)=0.1 v(ga)=0.1 v(gb)=0.75"),
    "two capacitors, one source for each, one difference": ("i1 0 a 0\nc1 a 0 1p\nr1 a 0 1e18\nc2 b 0 1p\nr2 b 0 1e18\n", (("ia 0 a", 0, 1e-3), ("ib 0 b", 0, 1e-3)), "v(a)", 1, 8, ""),
}


def card(place, low, high, events, style, end):
    """The source with its pulses at `events`, (time, width, edge) each, as a pwl or, where there is one or an even row of them, as a pulse."""
    # A pulse with a period goes on to the end of the run: one alone, or a row that fills it.
    if style == "pulse" and (len(events) == 1 or events[-1][0] + events[1][0] - events[0][0] >= end and len({round((b[0] - a[0]) / end, 12) for a, b in zip(events, events[1:])}) == 1):
        at, width, edge = events[0]; period = events[1][0] - at if len(events) > 1 else 10 * end
        return f"{place} pulse({low} {high} {at:.17g} {edge:.6g} {edge:.6g} {width - edge:.9g} {period:.17g})\n"
    corners = [(0.0, low)]
    for at, width, edge in events: corners += [(at, low), (at + edge, high), (at + width, high), (at + width + edge, low)]
    return f"{place} pwl(" + " ".join(f"{t:.17g} {v:g}" for t, v in corners) + ")\n"


def run(who, deck, line, read):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as f:
        ng = who == "NG"; open(f + "/d.cir", "w").write("counted\n" + deck + (f".options klu\n.control\ntran {line}\nset wr_singlescale\nwrdata o.data {read}\nquit\n.endc\n.end\n" if ng else f".tran {line}\n.end\n"))
        try: r = subprocess.run([P[who], *(["-b", "d.cir"] if ng else ["d.cir", "out=o.data", "threads=1"])], cwd=f, capture_output=True, text=True, timeout=40, preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_DATA, (2 << 30, 2 << 30)))
        except subprocess.TimeoutExpired: return None, "over 40 s"
        rows = [x.replace(",", " ").split() for x in open(f + "/o.data")] if os.path.exists(f + "/o.data") else []; said = r.stdout + r.stderr
        if ng: return (float(rows[-1][1]), "") if rows and "aborted" not in said else (None, "")
        warned = " ".join(re.findall(r"warning: (.*)", said)); return (float(rows[-1][rows[0].index(read)]), warned) if len(rows) > 1 and r.returncode == 0 else (None, warned)


def draw(name, seed):
    r = random.Random(f"{name} {seed}"); cards, sources, read, scale, most, given = CIRCUITS[name]; end = r.choice((1e-3, 1e-2, 1.0, 50.0, 100.0)); points = r.choice((50, 100, 1000))
    count = r.randint(1, most) if len(sources) == 1 else len(sources) * r.randint(1, max(1, most // len(sources))); width = 10 ** r.uniform(-12, -9); edge = width * r.choice((0.01, 0.1, 0.3))
    where = r.choice(("anywhere", "anywhere", "early", "late", "on a print point", "close together", "even row"))
    if where == "anywhere": at = sorted(r.uniform(0.01, 0.98) * end for _ in range(count))
    if where == "early": at = [1e-9 * (k + 1) * 20 for k in range(count)]
    if where == "late": at = [end - 2e-8 * (count - k) for k in range(count)]
    if where == "on a print point": at = sorted(r.sample(range(1, points), count)); at = [k * end / points - r.choice((0, 0.5, 1)) * width for k in at]
    if where == "close together": first = r.uniform(0.1, 0.9) * end; gap = r.choice((2.5, 5, 30)) * width; at = [first + k * gap for k in range(count)]
    if where == "even row": at = [(k + 0.37) * end / count for k in range(count)]
    order = [k % len(sources) for k in range(count)]
    if len(sources) > 1 and r.random() < 0.5: order = [1 - k for k in order]
    return cards, sources, read, scale, given, end, points, at, width, edge, order, r.choice(("pulse", "pwl")), where


def one(job):
    name, seed = job; cards, sources, read, scale, given, end, points, at, width, edge, order, style, where = draw(name, seed)
    gap = min((b - a for a, b in zip(at, at[1:])), default=1); pack = 2e-8 if gap > 2e-8 else gap  # pulses that lie close keep their distance
    def deck(times, stretch, last, style=style):
        w, e = width * stretch, edge * stretch
        return cards + "".join(card(place, low, high, ev, style, last) if (ev := [(t, w, e) for t, k in zip(times, order) if k == n]) else f"{place} {low}\n" for n, (place, low, high) in enumerate(sources)) + (f".ic {given}\n" if given else "")
    packed = [1e-8 + k * pack for k in range(len(at))]; last = packed[-1] + 3e-8
    fine = {(who, s): run(who, deck(packed, s, last, "pwl"), f"{last / 1000:.6g} {last:.9g} 0 {min(last / 2000, width / 5):.6g}" + (" uic" if given else ""), read)[0] for who, s in (("BEFORE", 1), ("NG", 1), ("BEFORE", 0.9), ("BEFORE", 1.1))}
    say = f"{name} {seed}: {len(at)} of {width:.2g} s, edge {edge:.1g}, {style}, {where}, run {end:g} s of {points}"
    if None in fine.values() or abs(fine["BEFORE", 1] - fine["NG", 1]) > 0.05 * scale: return say, name, None, None
    if max(fine.values()) - min(fine.values()) > 0.1 * scale: return say, name, None, "edge"
    true = fine["BEFORE", 1]; out = {}
    for who in P:
        v, warned = run(who, deck(at, 1, end), f"{end / points:.9g} {end:.17g}" + (" uic" if given else ""), read)
        out[who] = ("gives up" if v is None else "right" if abs(v - true) < 0.05 * scale else "wrong, told" if re.search("pulse|corner|merge|short|lost|step", warned) else "WRONG", v)
    return say, name, true, out


if __name__ == "__main__":
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 400; names = [c for c in CIRCUITS if " ".join(sys.argv[2:]) in c]; jobs = [(names[k % len(names)], k // len(names)) for k in range(n)]
    c, by, faults = collections.defaultdict(collections.Counter), collections.defaultdict(collections.Counter), 0
    with ThreadPoolExecutor(4) as pool:
        for say, name, true, out in pool.map(one, jobs):
            if true is None: c[name]["not judged" + (", on an edge" if out else ", no truth")] += 1; continue
            for who, (what, _) in out.items(): by[who][what] += 1
            c[name]["main {}, ours {}".format(out["BEFORE"][0], out["OURS"][0])] += 1
            ours, before = out["OURS"][0], out["BEFORE"][0]
            faults += ours == "WRONG" != before or ours != "right" == before
            if ours == "WRONG" or ours != "right" == before: print(f"{say}: right {true:.4g}; " + ", ".join(f"{w} {o[0]}" + (f" {o[1]:.4g}" if o[1] is not None else "") for w, o in out.items()), flush=True)
    for name, x in c.items(): print(f"{name}: " + "; ".join(f"{v} {k}" for k, v in x.most_common()))
    for who in P: print(who, dict(by[who]))
    print(f"{faults} faults")
    sys.exit(faults > 0)
