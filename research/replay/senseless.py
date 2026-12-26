"""OLD=<vs-driver> NEW=<vs-driver> senseless.py <circuits> <first seed>: banks of BSIM4 on the driver whose nodes run to numbers beyond all sense: sources that jump to 1e2..1e200 V,
at gates, at drains behind 1 mOhm..10 kOhm, at the bulk, on one transistor, on a lane of a vector, on whole blocks. Old against new, everything written but the clock."""
import collections, os, random, re, resource, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
OLD, NEW = (os.path.abspath(os.environ[k]) for k in ("OLD", "NEW"))
PINS = [[], [], ["accuracy.reltol=1e-5"], ["accuracy.reltol=0.01"]]  # not bypass=none: it turns replay off
PERF = shutil.which("perf")
CARD = "bsim4va {n} geometry l=1e-07 w=4e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06 parameters type={t} toxe=1.8e-09 toxm=1.8e-09 toxp=1.5e-09 k1=0.5 k2=-0.1"
def deck(seed):
    r = random.Random(seed); n = r.choice([512, 513, 576, 640, 1000, 1024, 1025]); nodes = ["vdd", "wild"]; E = ["vdc vdd 0 1.2"]; X = []; K = r.randint(1, 4)
    for k in range(K): nodes.append(f"s{k}"); E.append(f"vpulse s{k} 0 0 1.2 {r.uniform(5, 100)}e-12 2e-11 2e-11 4.5e-10 1e-9")
    volts = r.choice([1, -1]) * 10 ** r.choice([r.uniform(1, 4), r.uniform(4, 30), r.uniform(30, 200)]); at = r.uniform(100, 400)
    E.append(f"vpulse wild 0 0 {volts:.6g} {at:.4g}e-12 {r.choice([1e-12, 1e-15, 5e-11])} 1e-12 {r.choice([1e-12, 3e-11])} 1")
    where = r.choice(["gate", "drain", "drain", "bulk", "source"]); who = r.choice(["one", "one", "lane", "block", "first of 64", "last of 64", "random", "all"]); one = r.randrange(n); lane = r.randrange(8)
    hit = lambda k: {"one": k == one, "lane": k % 8 == lane, "block": k // 64 == 2, "first of 64": k % 64 == 0, "last of 64": k % 64 == 63, "random": r.random() < .1, "all": True}[who]
    ohms = r.choice([1e-3, 1, 1e4]); quiet = r.choice([0, 0, .1, .5]); hits = 0
    for k in range(n):
        d = f"d{k}"; nodes.append(d); E += [f"r {d} vdd 10000", f"c {d} 0 1e-15"]; t = [d, "vdd" if r.random() < quiet else f"s{r.randrange(K)}", "0", "0"]
        if hit(k):
            hits += 1
            if where == "drain": E.append(f"r {d} wild {ohms}")
            else: t[{"gate": 1, "source": 2, "bulk": 3}[where]] = "wild"
        X.append(f"m c {' '.join(t)} 1")
    seen = r.sample([f"d{k}" for k in range(n)], 50) + ["wild"]
    return "\n".join([f"node {x}" for x in nodes] + ["card c " + CARD.format(n=n, t="1.0")] + E + X + ["tran 1e-11 6e-10", "watch " + " ".join(seen), ""]), f"{n}, {volts:.3g} V at {at:.0f} ps on {where} of {who} ({hits})"
COUNT = {}
def limits(): resource.setrlimit(resource.RLIMIT_CPU, (300, 300)); resource.setrlimit(resource.RLIMIT_DATA, (6 << 30, 6 << 30))
def run(p, text, words):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        open(d + "/a.txt", "w").write(text); q = subprocess.run([PERF, "stat", "-x,", "-o", d + "/s", "-e", "instructions:u", p, "a.txt", "o", *words], cwd=d, capture_output=True, preexec_fn=limits)
        t = open(d + "/o").read() if os.path.exists(d + "/o") else ""
        COUNT[p, words[0], hash(text)] = int(re.search(r"(?m)^(\d+),,instr", open(d + "/s").read())[1])
        return q.returncode, re.sub(r"[\d.]+ m?s\b", "", q.stderr.decode()[-300:]), "\n".join(l for l in t.split("\n") if l.startswith(("status", "steps", "row", "iterations", "newton", "failed")))
def one(seed):
    text, what = deck(seed); pins = PINS[seed % 4]; a = run(OLD, text, ["workers=1", "repeats=1", *pins]); W = [1, 3] + [16] * (seed % 3 == 0)
    got = {w: run(NEW, text, [f"workers={w}", "repeats=1", *pins]) for w in W}; bad = [w for w in W if got[w] != a]
    return seed, bad, what, pins, a[0], a[1][-90:], (re.findall(r"status.*", a[2]) or ["none"])[0], a[2].count("\nrow"), COUNT[NEW, "workers=1", hash(text)] / COUNT[OLD, "workers=1", hash(text)]
if __name__ == "__main__":
    n, first = int(sys.argv[1]), int(sys.argv[2]); ends = collections.Counter(); bad = 0; rows = 0; reached = 0; reached_failed = 0
    with ThreadPoolExecutor(int(os.environ.get("JOBS", 4))) as pool:
        for g in pool.map(one, range(first, first + n)):
            ends[g[4], g[6], g[5] if g[4] else ""] += 1; rows += g[7] > 5; reached += abs(g[8] - 1) > .002; reached_failed += abs(g[8] - 1) > .002 and "complete" not in g[6]
            if g[1]: bad += 1; print("DIFFERS", *g, flush=True)
    print(f"{n} circuits, {bad} different, {rows} with more than five rows; {reached} reached the new way (instructions off by over 0.2%), {reached_failed} of those end failed"); [print(c, *k) for k, c in ends.most_common(12)]
