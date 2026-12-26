#!/usr/bin/env python3
"""Short things in long runs: tanks, crystals, bits and edges of nanoseconds in runs of seconds to a quarter of an hour, against their exact answers, and the runs that have no answer or only seem to.
OURS=<circuit-spice> [BEFORE=<circuit-spice of main>] [JOBS=4] long_runs.py [word of a name]     half a minute for all, on two programs
The truth: the circuits are linear and their sources straight between corners, so the answer is matrix exponentials from corner to corner. A ring is judged by its height, for its phase drifts by a
twentieth at the default tolerance in a run of any length; what does not ring by the worst point. `decks/long.txt` says of each deck how it ends, and that is the judge there; none may take a minute.
Exit 1: OURS is off by a twentieth more than BEFORE; or off by over a tenth and says nothing where BEFORE is not; or gives up where BEFORE ends; or a deck ends otherwise than it should.
DECISIONS SC19 to SC24. 26 December 2026, corner-value d7c4761c: of 113 circuits 87 within a tenth, 10 off and told, 9 give up, 7 off and silent. Of the seven three are as far off in a run of their own
length, and four, tanks of 1.5 GHz behind edges of 1 ns, 18 to 30% for 4 to 8 there: open, in the log. Main 61622f92, before SC20, has 81 faults against it."""
import collections, os, re, resource, subprocess, sys, tempfile, time
from concurrent.futures import ProcessPoolExecutor
import numpy as np
P = {who: os.path.abspath(os.environ[who]) for who in ("OURS", "BEFORE") if os.environ.get(who)}
HERE = os.path.dirname(os.path.abspath(__file__))
Linear = collections.namedtuple("Linear", "cards line matrix drive corners window period")  # x' = matrix x + drive u, x[0] = v(a), at rest before the first corner; `period`: it rings


def exact(c, times):
    """v(a) at the ascending `times`"""
    A, B, n = c.matrix, c.drive, len(c.matrix); w, V = np.linalg.eig(A); inverse = np.linalg.inv(V); solve = np.linalg.inv(A); x = np.zeros(n); out = np.zeros(len(times))
    ends = [*c.corners, (np.inf, c.corners[-1][1])]
    for (a, u), (b, v) in zip(ends, ends[1:]):
        slope = (v - u) / (b - a) if b < np.inf else 0.0; line = -solve @ B * slope; level = -solve @ (B * u - line)
        def state(since): return np.real((V[None] * np.exp(np.outer(since, w))[:, None, :]) @ (inverse @ (x - level))) + level + np.outer(since, line)
        i, j = np.searchsorted(times, [a, b])
        if j > i: out[i:j] = state(times[i:j] - a)[:, 0]
        if b < np.inf: x = state(np.array([b - a]))[0]
    return out


def pulse(edge, width, top, start=1e-9): return [(0, 0), (start, 0), (start + edge, top), (start + edge + width, top), (start + 2 * edge + width, 0)]
def card(name, corners): return f"{name} pwl(" + " ".join(f"{t:.17g} {v:g}" for t, v in corners) + ")\n"
def tank(f, z, q, corners, line, more=""):
    l, c, r = z / (2 * np.pi * f), 1 / (2 * np.pi * f * z), q * z
    return Linear(card("i1 0 a", corners) + f"l1 a 0 {l:.12g}\nc1 a 0 {c:.12g}\nr1 a 0 {r:g}\n" + more, line, np.array([[-1 / (r * c), -1 / c], [1 / l, 0]]), np.array([1 / c, 0]), corners, corners[-1][0] + 50 / f, 1 / f)
def rc(tau, corners, line):
    return Linear(card("v1 s 0", corners) + f"r1 s a 50\nc1 a 0 {tau / 50:.12g}\n", line, np.array([[-1 / tau]]), np.array([1 / tau]), corners, corners[-1][0] + 10 * tau, 0)


def circuits():
    struck = pulse(1e-10, 4e-10, 1e-3); tight = ".options reltol=1e-6 vntol=1e-9 abstol=1e-15\n"
    for end in (10, 70, 200, 500, 1000): yield f"tank of 1 GHz, {end} s", tank(1e9, 10, 3000, struck, f"{end / 50:g} {end}")
    for end in (10, 50, 200): yield f"tank of 1 GHz to 1e-6, {end} s", tank(1e9, 10, 3000, struck, f"{end / 50:g} {end}", tight)
    c0, l, c1, r1, r0 = 5e-12, 9.8947e-3, 2.5e-15, 40.0, 1e4; corners = pulse(1e-9, 1e-8, 1e-3)
    for end in (100, 3000): yield f"crystal of 32 MHz, {end} s", Linear(card("i1 0 a", corners) + "r0 a 0 10k\nc0 a 0 5p\nl1 a b 9.8947m\nc1 b d 2.5f\nr1 d 0 40\n", f"{end / 50:g} {end}", np.array([[-1 / (r0 * c0), -1 / c0, 0], [1 / l, -r1 / l, -1 / l], [0, 1 / c1, 0]]), np.array([1 / c0, 0, 0]), corners, 1e-6, 0)
    bits = [(t, v) for k in range(400) for t, v in ((k * 1e-8, (k * 7919 >> 3) & 1), (k * 1e-8 + 9e-9, (k * 7919 >> 3) & 1))]
    for end in (200, 600): yield f"400 bits into a line's coil, {end} s", Linear(card("v1 s 0", bits) + "r1 s b 50\nl1 b a 50n\nc1 a 0 20p\nr2 a 0 1k\n", f"{end / 50:g} {end}", np.array([[-1 / (1e3 * 20e-12), 1 / 20e-12], [-1 / 50e-9, -50 / 50e-9]]), np.array([0, 1 / 50e-9]), bits, 4.2e-6, 0)
    for end in (20, 50): yield f"an edge of 0.1 ns, {end} s", rc(5e-11, pulse(1e-10, 4e-10, 1), f"{end / 50:g} {end}")
    for edge, width in ((1e-10, 3e-10), (3e-11, 1e-9), (1e-9, 5e-9)):
        for end in (40, 80, 250):
            for tau in (2e-11, 2e-10, 3e-9): yield f"rc of {tau:g} s, edge {edge:g}, top {width:g}, {end} s", rc(tau, pulse(edge, width, 1), f"{end / 50:g} {end}")
    for edge, width in ((1e-10, 3e-10), (1e-9, 2e-9)):
        for f in (4e8, 1.5e9):
            for q in (3, 30, 1000):
                for more in ("", ".options reltol=1e-5\n"):
                    for end in (40, 80, 250): yield f"tank of {f:g} Hz, q {q}{', to 1e-5' if more else ''}, edge {edge:g}, top {width:g}, {end} s", tank(f, 100, q, pulse(edge, width, 1e-3), f"{end / 50:g} {end}", more)


def run(who, text):
    """how it ended, what it said, its times and v(a), its seconds"""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as f:
        open(f + "/d.cir", "w").write(text); began = time.time()
        try: r = subprocess.run([P[who], "d.cir", "out=o.csv", "threads=1"], cwd=f, capture_output=True, text=True, timeout=120, preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_DATA, (3 << 30, 3 << 30)))
        except subprocess.TimeoutExpired: return "no end", "", None, None, 120.0
        took = time.time() - began; said = " ".join(re.findall(r"warning: (.*)", r.stdout + r.stderr)); t = v = None
        if os.path.exists(f + "/o.csv"):
            names = open(f + "/o.csv").readline().strip().split(",")
            if "v(a)" in names: t, v = np.loadtxt(f + "/o.csv", delimiter=",", skiprows=1, ndmin=2, usecols=(0, names.index("v(a)"))).T
        return "gives up" if "NOT COMPLETE" in r.stdout else "ends" if r.returncode == 0 else "no run", said, t, v, took


def judge(job):
    name, c, who = job; state, said, t, v, _ = run(who, name + "\n" + c.cards + ".tran " + c.line + "\n.end\n")
    if state != "ends": return state, None, bool(said)
    fine = np.linspace(0, c.window, 200001); truth = exact(c, fine); peak = np.abs(truth).max(); here = t <= c.window
    if not c.period: return state, np.abs(v - exact(c, t))[here].max() / peak, bool(said)
    late = c.window - 5 * c.period; height = lambda x, y: np.abs(y[(x >= late) & (x <= c.window)]).max(initial=0)
    return state, max(abs(np.abs(v[here]).max() - peak), abs(height(t, v) - height(fine, truth))) / peak, bool(said)


if __name__ == "__main__":
    word = " ".join(sys.argv[1:]); faults = 0; every = [(n, c) for n, c in circuits() if word in n]; whos = [w for w in ("BEFORE", "OURS") if w in P]; far = collections.defaultdict(list); states = collections.defaultdict(collections.Counter)
    with ProcessPoolExecutor(int(os.environ.get("JOBS", 4))) as pool: got = dict(zip([(n, w) for n, _ in every for w in whos], pool.map(judge, [(n, c, w) for n, c in every for w in whos])))
    show = lambda g: g[0] if g[1] is None else f"off by {g[1]:.1%}" + (", told" if g[2] else "")
    for name, _ in every:
        ours = got[name, "OURS"]; before = got.get((name, "BEFORE")); bad = False
        if before: bad = (before[0] == "ends" != ours[0]) or (ours[1] is not None and before[1] is not None and (ours[1] > before[1] + 0.05 or (ours[1] > 0.1 and not ours[2] and (before[1] <= 0.1 or before[2])))); faults += bad
        if bad or not name.startswith(("rc", "tank of 4", "tank of 1.5")): print(f"{'FAULT ' if bad else ''}{name}: {show(ours)}" + (f"; before {show(before)}" if before else ""), flush=True)
        for w in whos: g = got[name, w]; states[w]["gives up" if g[1] is None else "within a tenth" if g[1] <= 0.1 else "off, told" if g[2] else "OFF, SILENT"] += 1
    for w in whos: print(w, dict(states[w]))
    parts = re.split(r"(?m)^=== (.*)$", open(HERE + "/decks/long.txt").read())[1:]; stage = "vdd vdd 0 1.2\nrin in g 100\ncg g 0 5f\nm1 out g 0 0 n w=1u l=0.1u\nm2 out g vdd vdd p w=2u l=0.1u\nc1 out 0 5f\n.model n nmos level=1 vto=0.3 kp=300u\n.model p pmos level=1 vto=-0.3 kp=120u\n"
    clock = card("vin in 0", [(0, 0)] + [(k * 1e-10 + t, v) for k in range(1000) for t, v in ((1e-11, 0), (1.1e-11, 1.2), (6e-11, 1.2), (6.1e-11, 0))])
    parts += ["a clock of 10 GHz for 100 ns, then a second of rest", "\n* ends\n" + clock + stage + ".tran 20m 1\n", "the same with a switch behind it", "\n* ends\n" + clock + stage + "r2 vdd s1 1k\nc1s s1 0 2f\ns1 s1 0 g 0 w1\n.model w1 sw vt=0.6 vh=0.05 ron=100 roff=1g\n.tran 20m 1\n"]
    for title, body in zip(parts[::2], parts[1::2]):
        if word not in title: continue
        wanted = re.search(r"(?m)^\* (ends|gives up)(?:, names (\w+))?", body); state, said, t, _, took = run("OURS", title + body + ".end\n"); bad = state != wanted[1] or took > 60 or (wanted[2] and not re.search(rf"\b{wanted[2]} turns there without rest", said)); faults += bool(bad)
        print(f"{'FAULT ' if bad else ''}{title}: {state}, {took:.1f} s" + (f", wanted: {wanted[1]}{', by the name ' + wanted[2] if wanted[2] else ''}" if bad else ""), flush=True)
    print(faults, "faults"); sys.exit(int(faults > 0))
