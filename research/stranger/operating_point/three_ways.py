"""Random circuits of oxide MOS (Meyer) on floating gates: the operating point against three runs in time that reach the same volts by other ways: supply first, input first, both at once. And whether what must not matter moves the operating point.
OURS=<circuit-spice> three_ways.py      where the three ways part no single number is right: the Meyer charges of levels 1, 2, 3, 6 and 9 go by the path"""
import os, random, subprocess, sys, tempfile
P = os.path.abspath(os.environ["OURS"])
def run(t):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        open(d + "/a.cir", "w").write(t); q = subprocess.run([P, "a.cir", "out=o", "threads=1"], cwd=d, capture_output=True, text=True, timeout=300); return q, (open(d + "/o").read().strip().split("\n") if os.path.exists(d + "/o") else [])
def last(t, col="v(g1)"):
    q, A = run(t); return float(A[-1].split(",")[A[0].split(",").index(col)]) if len(A) > 1 and col in A[0].split(",") and q.returncode in (0,) else None
from concurrent.futures import ThreadPoolExecutor
def make(s):
    r = random.Random(s); vdd = r.choice([1.2, 3.3, 5]); vin = r.choice([0, .5, 1]) * vdd; E = []; M = []
    for i in range(r.randint(1, 4)):
        lv = r.choice([1, 2, 3, 6, 9]); p = r.random() < .4; M.append(f".model x{i} {'pmos' if p else 'nmos'}(level={lv} vto={'-' if p else ''}{r.choice([.3, .6, .9])} tox={r.choice(['4n', '10n'])} {'nsub=1e17' if lv != 1 else 'kp=100u'} {r.choice(['', 'cgso=0.3n cgdo=0.3n', 'gamma=0.5 phi=0.8'])})"); rail = "vdd" if p else "0"
        E.append(f"m{i} d{i} g{r.randint(1, 2)} {rail} {rail} x{i} w={r.choice([1, 5])}u l={r.choice([.5, 2])}u"); E.append(f"r{i} d{i} {r.choice(['in', '0' if p else 'vdd'])} {r.choice(['1k', '100k'])}")
    E += [f"ca g1 {r.choice(['in', 'vdd'])} {r.choice(['1f', '10f'])}", f"cb g2 {r.choice(['0', 'g1', 'vdd'])} {r.choice(['1f', '10f'])}"]; return M, E, vdd, vin
def one(s):
    M, E, vdd, vin = make(s); t = lambda a, b, c, x="": "\n".join(["* path", *M, f"vdd vdd 0 {a}", f"vin in 0 {b}", *E, ".options reltol=1e-5" + x, c, ".end", ""]); op = t(vdd, vin, ".op")
    up = lambda v, T: f"pwl(0 0 {T}n 0 {T + 10}n {v})"; tr = ".tran 0.05n 200n uic"; W = [t(up(vdd, 1), up(vin, 50), tr), t(up(vdd, 50), up(vin, 1), tr), t(up(vdd, 1), up(vin, 1), tr)]; out = []
    for g in ("v(g1)", "v(g2)"):
        o, w = last(op, g), [last(x, g) for x in W]; turns = [last(t(vdd, vin, ".op", x), g) for x in (" gmin=1e-15", " vntol=1e-10 abstol=1e-15")]
        if None in (o, *w, *turns): return s, None
        out.append((max(min(w) - o, o - max(w), 0), max(w) - min(w), max(abs(x - o) for x in turns), g, o, w))
    return s, max(out)
if __name__ == "__main__":
    with ThreadPoolExecutor(4) as pool: R = list(pool.map(one, range(200)))
    G = [(x, s) for s, x in R if x]; print(len(G), "of 200 with all their runs"); q = lambda v: "middle %.3g, nine tenths %.3g, greatest %.3g mV" % tuple(1e3 * sorted(v)[int(k * (len(v) - 1))] for k in (.5, .9, 1))
    print("three ways apart:", q([x[1] for x, _ in G])); print("operating point outside of what they span:", q([x[0] for x, _ in G])); print("moved by gmin, vntol, abstol:", q([x[2] for x, _ in G]))
    for x, s in sorted(G, reverse=True)[:4]: print(s, x[3], "op %.5f" % x[4], "ways", ["%.5f" % v for v in x[5]], "outside %.2f mV" % (1e3 * x[0]))
