"""Drawn circuits of SOI, MESFETs and HEMTs on one or two gates that only capacitors (and their own leaks) hold: the operating point against what five slow ways in time span, and whether an element that must not matter moves it.
OURS=<circuit-spice> [RISE=<seconds>] [KINDS="soi56 hfet2"] [MANY=40] slow_rise.py      SOI wants RISE=100: its body is not at rest after 30 s"""
import random, collections, concurrent.futures as F
import os, re, subprocess, sys, tempfile
OURS = os.path.abspath(os.environ["OURS"])
def last(text, node="v(g)"):
    with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="sl.") as d:
        open(d + "/a.cir", "w").write(text)
        try: p = subprocess.run([OURS, "a.cir", "out=o.csv", "format=csv", "threads=1"], cwd=d, capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired: return "late"
        if p.returncode: return "none: " + next((l[-90:] for l in (p.stdout + p.stderr).split("\n") if "refused" in l or "warning" in l), "?")
        L = open(d + "/o.csv").read().strip().split("\n"); return float(L[-1].split(",")[L[0].split(",").index(node)])
say = lambda x: f"{x:.5f}" if isinstance(x, float) else x
KINDS = {"soi55": ("m", "nmos", "pmos", 55, lambda r: f"vth0={{s}}{r.choice([.3, .5])} tox={r.choice(['4n', '8n'])} tsi={r.choice(['50n', '100n'])}", "w=1u l=0.25u", 1.5), "soi56": ("m", "nmos", "pmos", 56, lambda r: f"vth0={{s}}{r.choice([.3, .5])} tox={r.choice(['4n', '8n'])}", "w=1u l=0.25u", 1.5),
         "mes1": ("z", "nmf", "pmf", 1, lambda r: f"vto=-{r.choice([.5, 1, 2])} beta=1m cgs={r.choice(['0.1p', '1p'])} cgd=0.2p is={r.choice(['1e-14', '1e-12'])}", "area=1", 2), "mesa": ("z", "nmf", "pmf", 2, lambda r: f"vto=-{r.choice([.5, 1])}", "l=1u w=20u", 2),
         "hfet1": ("z", "nhfet", "phfet", 5, lambda r: f"vto={r.choice([.15, .3])}", "l=1u w=20u", 1.5), "hfet2": ("z", "nhfet", "phfet", 6, lambda r: f"vto={r.choice([.13, .3])}", "l=1u w=20u", 1.5)}
def job(a):
    kind, seed = a; r = random.Random(f"{kind}{seed}"); letter, n, p, level, card, el, vdd = KINDS[kind]; M, E = [], []; two = r.random() < .4; vin = r.choice([0, .4, .7, 1]) * vdd
    for i in range(r.randint(1, 3)):
        neg = letter == "m" and r.random() < .4; M.append(f".model x{i} {p if neg else n}(level={level} {card(r).replace('{s}', '-' if neg else '')})"); g = "g2" if two and i % 2 else "g"; rail = "vdd" if neg else "0"
        E += [f"{letter}{i} d{i} {g} {rail}{' ' + rail if letter == 'm' else ''} x{i} {el}", f"rd{i} d{i} {'0' if neg else r.choice(['vdd', 'in'])} {r.choice(['10k', '1meg'])}"]
    E += [f"ca in g {r.choice(['1f', '10f', '100f'])}", f"cb g {r.choice(['0', 'vdd'])} {r.choice(['1f', '10f', '100f'])}"] + ([f"cc g2 {r.choice(['g', '0', 'in'])} 10f", "cd g2 0 5f"] if two else [])
    deck = lambda a, b, c, E=E: "\n".join([f"* slow {kind} {seed}", *M, f"vdd vdd 0 {a}", f"vin in 0 {b}", *E, c, ".end", ""]); T = float(os.environ.get("RISE", 1.0 if letter == "m" else .1)); up = lambda t0, v: f"pwl(0 0 {t0} 0 {t0 + T} {v})"; tr = f".tran {T / 10} {30 * T} uic"
    ops = [last(deck(vdd, vin, ".op")), last(deck(vdd, vin, ".op", E[::-1])), last(deck(vdd, vin, ".op", ["rq q 0 1k"] + E))]
    ways = [last(deck(up(T, vdd), up(T, vin), tr)), last(deck(up(T, vdd), up(4 * T, vin), tr)), last(deck(up(4 * T, vdd), up(T, vin), tr)), last(deck(up(T, vdd), f"pwl(0 0 {T} 0 {2 * T} {vin + .5} {4 * T} {vin + .5} {5 * T} {vin})", tr)), last(deck(up(T, vdd), f"pwl(0 0 {T} -1 {4 * T} -1 {5 * T} {vin})", tr))]
    return kind, seed, ops, ways, deck(vdd, vin, ".op")
R = collections.defaultdict(list)
with F.ThreadPoolExecutor(12) as pool:
    for kind, seed, ops, ways, text in pool.map(job, [(k, s) for k in os.environ.get('KINDS', ' '.join(KINDS)).split() for s in range(int(os.environ.get('MANY', 40)))]):
        if not all(isinstance(x, float) for x in ops): R[kind].append(("no point", seed, ops)); continue
        W5 = [w for w in ways if isinstance(w, float)]
        if len(W5) < 3: R[kind].append(("no truth", seed, ways)); continue
        R[kind].append((1e3 * max(min(W5) - ops[0], ops[0] - max(W5), 0), seed, 1e3 * (max(W5) - min(W5)), 1e3 * (max(ops) - min(ops)), ops[0], W5, text))
for kind, L in R.items():
    N = [x for x in L if not isinstance(x[0], str)]; out = sorted(x[0] for x in N); print(f"{kind:6} {len(N)} judged of {len(L)}, {collections.Counter(x[0] for x in L if isinstance(x[0], str))}; outside of the ways: middle {out[len(out) // 2]:.3g}, greatest {out[-1]:.3g} mV; over 1 mV {sum(o > 1 for o in out)}; ways apart at most {max(x[2] for x in N):.3g} mV; moved by order or a resistor at most {max(x[3] for x in N):.3g} mV")
    for x in sorted(N, reverse=True, key=lambda x: x[0])[:2]:
        if x[0] > 1: print("    seed", x[1], "op %.5f" % x[4], "ways", ["%.5f" % w for w in x[5]])
    for x in [x for x in L if isinstance(x[0], str)][:2]: print("   ", x[0], x[1], [say(v)[:70] for v in x[2]][:2])
