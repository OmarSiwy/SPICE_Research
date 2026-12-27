"""OLD=<circuit-spice> NEW=<circuit-spice> NG=<ngspice 47> island.py <circuits> <first seed>: gates and bases that only capacitors hold, with the inner nodes of a device behind them; alone, beside a true state, beside a loop that comes to no rest, in several islands.
The truth is three slow ways in time from zero volts (both sources at once, the supply first, the input first), run by OLD, whose transient is not under test, and ngspice 47's slow rise where it has the models. Where the three part by over 0.1 mV no number is right.
Ends red if fewer were judged than ENOUGH of those set out, if a point is lost or made wrong, if what OLD refuses is answered wrong, if NEW says something on a right circuit that OLD does not, or if 3 or 16 threads move a byte.
WIRES=1 draws wires of a milliohm to 10 kiloohms on six devices in ten and gates that leak among them, with rises of RISE seconds for what leaks (.1; a leak of 1e-17 S on a femtofarad wants 100)."""
import collections, os, random, re, resource, subprocess, sys, tempfile, concurrent.futures as F
P = {k: os.path.abspath(os.environ[k]) for k in ("OLD", "NEW")}; NG = os.path.abspath(os.environ["NG"])
for f in (*P.values(), NG): os.access(f, os.X_OK) or sys.exit(f"CANNOT START: no program {f}")
def limits(): resource.setrlimit(resource.RLIMIT_CPU, (40, 40)); resource.setrlimit(resource.RLIMIT_DATA, (5 << 30,) * 2)
WORDS = {}; WIRES = os.environ.get("WIRES")
def run(who, text, threads=1):
    """the last row by name, or a word; what it said beside goes into WORDS"""
    with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="il.") as d:
        open(d + "/a.cir", "w").write(text); p = subprocess.run([P[who], "a.cir", "out=o.csv", "format=csv", f"threads={threads}"], cwd=d, capture_output=True, text=True, preexec_fn=limits); WORDS[who, text] = {re.sub(r"a\.cir:\d+: |, may drift from there in a long run", "", l) for l in (p.stderr + p.stdout).split("\n") if "warning" in l or "refused" in l}
        if p.returncode: return next((l[-110:] for l in p.stderr.split("\n") + p.stdout.split("\n") if "refused" in l), None) or next((l[-110:] for l in (p.stderr + p.stdout).split("\n") if "warning" in l and "no DC current" not in l), f"exit {p.returncode}")
        L = open(d + "/o.csv").read().strip().split("\n"); return dict(zip(L[0].split(","), map(float, L[-1].split(","))))
def theirs(text, nodes):
    text = re.sub(r"\n(\.tran[^\n]*)\n", lambda m: f"\n.control\n{m[1][1:]}\n" + "".join(f"print {n}[length({n})-1]\n" for n in nodes) + ".endc\n", text)
    with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="il.") as d:
        open(d + "/a.cir", "w").write(text); p = subprocess.run([NG, "-b", "a.cir"], cwd=d, capture_output=True, text=True, env={"HOME": d, "PATH": "/usr/bin"}, preexec_fn=limits)
        got = re.findall(r"(v\(\w+\))\S* = (\S+)", p.stdout); return {n: float(v) for n, v in got} if len(got) == len(nodes) and "aborted" not in p.stdout + p.stderr else None
some = lambda r, L: " ".join(w for w in L if r.random() < .3); R1 = lambda r: r.choice(["0.01", "0.1", "1", "5", "10"])
B4 = "toxe=1.8n toxp=1.5n toxm=1.8n k1=0.5 k2=-0.1 "
def b4(more): return lambda r, s: (f"{'nmos' if s > 0 else 'pmos'}(level=54 {B4} vth0={.3 * s:g} {more(r)})", "m", "w=0.8u l=0.1u ad=0.2p as=0.2p pd=2.1u ps=2.1u" + r.choice(["", " nrd=1 nrs=1", " nf=2"]))
KINDS = {f"bsim4 rgatemod={g}": b4(lambda r, g=g: f"rgatemod={g} rshg={R1(r)} xrcrg1=12 {some(r, ['rbodymod=1', 'rdsmod=1 rdsw=200 rsh=5', 'capmod=0', 'trnqsmod=0'])}") for g in (1, 2, 3)} | {
    "bsim4 leaks": b4(lambda r: f"rgatemod={r.choice([1, 2, 3])} rshg={r.choice(['1k', '10k'])} igcmod=1 igbmod=1"), "bsim4 no gate node": b4(lambda r: r.choice(["rbodymod=1", "rdsmod=1 rdsw=200 rsh=5", "rbodymod=1 rdsmod=1"])),
    "bsim3": lambda r, s: (f"{'nmos' if s > 0 else 'pmos'}(level=8 version=3.3.0 vth0={.4 * s} tox=4n rsh={R1(r)})", "m", "w=1u l=0.25u nrd=2 nrs=2"),
    "psp103": lambda r, s: (f"psp103va(type={s} rshg={R1(r)} {some(r, ['toxo=2n', 'swjuncap=3', 'rsh=5'])})", "m", "w=1u l=0.13u"), "psp104": lambda r, s: (f"psp104va(type={s} rshg={R1(r)} {some(r, ['toxo=2n'])})", "m", "w=1u l=0.13u"),
    "finfet": lambda r, s: (f"{'nmos' if s > 0 else 'pmos'}(level=72 {some(r, ['rgatemod=1', 'rdsmod=1', 'nqsmod=1 rgatemod=1'])})", "m", "l=20n nfin=3"), "mosvar": lambda r, s: (f"mosvar(level=1000 lmin=0.1u lmax=10u wmin=0.1u wmax=100u vfbo=-0.04 nsubo=3.8e23 rshs=700 rend=4e-4 uac=0.06 cfrl=1e-9 toxo=7n rshg={R1(r)})", "n", "w=5u l=0.5u"),
    "soi55": lambda r, s: (f"{'nmos' if s > 0 else 'pmos'}(level=55 {some(r, ['tox=5n', 'rsh=5'])})", "m", "w=1u l=0.25u"), "soi56": lambda r, s: (f"{'nmos' if s > 0 else 'pmos'}(level=56 {some(r, ['tox=5n', 'rsh=5'])})", "m", "w=1u l=0.25u"),
    "mesa": lambda r, s: (f"nmf(level=2 rg={R1(r)} rd={R1(r)} rs={R1(r)})", "z", "l=1u w=20u"), "hfet1": lambda r, s: (f"nhfet(level=5 rg={R1(r)} rd={R1(r)} rs={R1(r)})", "z", "l=1u w=20u"), "jfet2": lambda r, s: (f"njf(level=2 vto=-1 beta=1m rs={R1(r)} rd={R1(r)} rg={R1(r)} cgs=1p cgd=1p)", "j", ""),
    "vdmos": lambda r, s: (f"{'vdmosn' if s > 0 else 'vdmosp'}(vto={2 * s} kp=5 rd=0.05 rs=0.02 rg={R1(r)} cgdmax=1n cgdmin=0.1n cgs=0.5n cjo=1n is=1e-12)", "m3", ""),
    "hicumL2": lambda r, s: (f"hicuml2va(rbx={R1(r)} c10=2e-30 qp0=2e-14 ibeis=1e-18 cjei0=1e-14 cjci0=1e-14)", "q", ""), "mextram": lambda r, s: (f"bjt505(type=1 rbc={R1(r)} is=2e-17)", "q", ""), "gummel_poon": lambda r, s: (f"npn(is=1e-16 bf=100 rb={R1(r)} cje=10f cjc=10f)", "q", ""), "diode": lambda r, s: (f"d(is=1e-15 rs={R1(r)} cjo=10f)", "d", "")}
LEAK = {"bsim4 leaks", "soi55", "soi56", "mesa", "hfet1", "jfet2", "vdmos", "hicumL2", "mextram", "gummel_poon", "diode"}; NOT47 = {"psp103", "psp104", "finfet", "mosvar", "hicumL2", "mextram"}
def make(seed):
    r = random.Random(seed); names = list(KINDS); k0 = names[seed % len(names)]; vdd = r.choice([1.2, 1.2, 1.8]) if k0 != "vdmos" else 5; vin = r.choice([0, .4, .7, 1]) * vdd; M, E, said = [], [], [k0]; islands = r.choice([1, 1, 1, 2, 4]); slow = k0 in LEAK; ours = k0 in NOT47
    for g in range(islands):
        for i in range(r.randint(1, 3)):
            k = k0 if i == 0 else r.choice([k0] + [x for x in names if x not in LEAK]); s = r.choice([1, 1, -1]); card, letter, size = KINDS[k](r, s); x = f"{g}_{i}"; s = s if re.match("nmos|pmos|vdmos|psp", card) else 1; rail = "0" if s > 0 else "vdd"; ours |= k in NOT47; k == k0 or said.append(k)
            wire = r.random() < (.6 if WIRES else .15); n = f"g{g}"
            if wire: n = f"w{x}"; E.append(f"rw{x} g{g} {n} {r.choice(['1m', '5m', '50m', '1', '10', '100', '1k', '10k'] if WIRES else ['1k', '20k'])}")
            M.append(f".model x{x} {card}"); load = [f"rd{x} d{x} {'vdd' if s > 0 else '0'} {r.choice(['1k', '10k', '100k'])}"]
            E += {"m": [f"m{x} d{x} {n} {rail} {rail} x{x} {size}"] + load, "m3": [f"m{x} d{x} {n} {rail} x{x}"] + load, "z": [f"z{x} d{x} {n} 0 x{x} {size}"] + load, "j": [f"j{x} d{x} {n} 0 x{x}"] + load, "q": [f"q{x} d{x} {n} 0 0 x{x}"] + load, "n": [f"n{x} {n} b{x} 0 x{x} {size}", f"rb{x} b{x} 0 {r.choice(['100', '1k'])}"], "d": [f"d{x} {n} d{x} x{x}", f"rd{x} d{x} 0 1k"]}[letter]
        how = r.choice(["nothing", "one", "two", "two", "island"])
        if how != "nothing": E.append(f"ca{g} g{g} in {r.choice(['0.5f', '2f', '20f'])}")
        if how in ("two", "island"): E.append(f"cb{g} g{g} {f'g{r.randrange(islands)}' if how == 'island' and islands > 1 else '0'} {r.choice(['0.5f', '2f', '20f'])}")
    E = [e for e in E if e.split()[1] != e.split()[2]]; beside = r.choice(["", "", "", "psp104 held", "jfet2 held", "bsim4 held", "loop", "mos1 held"])
    if beside == "loop": E += [f"b9 lo 0 v={vdd / 2}-{vdd / 2}*tanh(100*(v(lx)-{vdd * .36:g}))", "r9 lo lx 1k", "r8 lx 0 9k"]; ours = True
    elif beside: k = beside.split()[0]; ours |= k == "psp104"; M.append(".model xh " + {"psp104": "psp104va(type=1 rshg=5)", "jfet2": "njf(level=2 vto=-1 beta=1m rs=5 cgs=1p)", "bsim4": f"nmos(level=54 {B4} vth0=0.3 rgatemod=1 rshg=10)", "mos1": "nmos(level=1 vto=0.4 kp=200u tox=4n)"}[k]); E += [f"{'j' if k == 'jfet2' else 'm'}h dh in 0 {'' if k == 'jfet2' else '0 '}xh{'' if k == 'jfet2' else ' w=1u l=0.13u'}", "rh dh vdd 10k"]
    if r.random() < .3: r.shuffle(E)
    deck = lambda a, b, c, E=E: "\n".join([f"* island {seed}", *M, f"vdd vdd 0 {a}", f"vin in 0 {b}", *E, c, ".end", ""]); T = float(os.environ.get("RISE", .1)) if slow else 1e-5; up = lambda t0, v: f"pwl(0 0 {t0:g} 0 {t0 + T:g} {v})"; tr = f".tran {T / 10:g} {30 * T:g} uic"
    return dict(seed=seed, said=" ".join(said), beside=beside, islands=islands, kind=k0, op=deck(vdd, vin, ".op"), nodes=[f"v(g{g})" for g in range(islands)], ways=[deck(up(T, vdd), up(T, vin), tr), deck(up(T, vdd), up(4 * T, vin), tr), deck(up(4 * T, vdd), up(T, vin), tr)], ours=ours,
        turned={"order": deck(vdd, vin, ".op", E[::-1]), "resistor": deck(vdd, vin, ".op", ["rq q 0 1k"] + E), "gmin": deck(vdd, vin, ".op\n.options gmin=1e-15"), "reltol": deck(vdd, vin, ".op\n.options reltol=1e-6")})
def one(seed):
    c = make(seed); a, b = run("OLD", c["op"]), run("NEW", c["op"]); w = [run("OLD", t) for t in c["ways"]]; t = {k: (run("OLD", v), run("NEW", v)) for k, v in c["turned"].items()}; tn = run("NEW", c["ways"][0]); tn = tn if seed % 6 else (tn if all(run("NEW", c["op"], k) == b for k in (3, 16)) else "threads"); return c, a, b, w, t, tn, None if c["ours"] else theirs(c["ways"][0], c["nodes"])
if __name__ == "__main__":
    count, first = int(sys.argv[1]), int(sys.argv[2]); q = lambda v: f"{1e3 * v:.4g} mV"; T = collections.defaultdict(collections.Counter); bad = []; still = []; apart = []; ng = []; words = collections.Counter(); timebad = 0; turned = collections.defaultdict(list); TOL = 1e-4
    with F.ThreadPoolExecutor(int(os.environ.get("JOBS", 12))) as pool:
        for c, a, b, w, t, tn, n in pool.map(one, range(first, first + count)):
            K = T[c["kind"]]; K["set out"] += 1; W3 = [x for x in w if isinstance(x, dict)]; who = f"{c['said']} | {c['beside']}"
            for k, (x, y) in t.items():
                if isinstance(x, dict) and not isinstance(y, dict): bad.append((c["seed"], f"POINT LOST with {k}", y, who))
                if isinstance(b, dict) and isinstance(y, dict): turned["new " + k].append((max(abs(y[m] - b[m]) for m in c["nodes"]), c["seed"], who[:40]))
                if isinstance(a, dict) and isinstance(x, dict): turned["old " + k].append((max(abs(x[m] - a[m]) for m in c["nodes"]), c["seed"], who[:40]))
            if isinstance(a, dict) and not isinstance(b, dict): bad.append((c["seed"], "POINT LOST", b, who))
            if not isinstance(b, dict): words["point: " + b[-70:]] += 1; K["no point"] += 1; continue
            if len(W3) < 3: words["in time: " + str([x for x in w if not isinstance(x, dict)][0])[-70:]] += 1; K["no truth"] += 1; continue
            timebad += tn != w[0] and tn != "threads"; tn == "threads" and bad.append((c["seed"], "3 OR 16 THREADS MOVE A BYTE", who)); V = [m for m in b if m[0] == "v"]; off = lambda p, N=V: max(max(min(x[m] for x in W3) - p[m], p[m] - max(x[m] for x in W3), 0) for m in N)
            span = max(max(x[m] for x in W3) - min(x[m] for x in W3) for m in c["nodes"])
            if span > TOL: K["ways part"] += 1; g = off(b, c["nodes"]); not isinstance(a, dict) and g > max(span, 1e-3) and bad.append((c["seed"], "REFUSED BEFORE, NOW OUTSIDE OF WAYS THAT PART", q(span), q(g), who)); apart.append((span, off(b, c["nodes"]) - (off(a, c["nodes"]) if isinstance(a, dict) else 9), c["seed"], who)); continue
            K["judged"] += 1; g = off(b, c["nodes"]); h = off(a, c["nodes"]) if isinstance(a, dict) else 9
            K["right on both" if max(g, h) <= TOL else "MENDED" if g <= TOL else "MADE WRONG" if h <= TOL else "still wrong"] += 1; K["bytes moved"] += a != b
            if h > TOL and g <= TOL: K["greatest mended, uV"] = max(K["greatest mended, uV"], round(1e6 * h))
            if g > TOL and h <= TOL: bad.append((c["seed"], "MADE WRONG", q(h), q(g), who))
            if h == 9: K["refused before"] += 1; g > TOL and bad.append((c["seed"], "REFUSED BEFORE, WRONG NOW", q(g), who))
            fresh = WORDS["NEW", c["op"]] - WORDS["OLD", c["op"]]
            if g <= TOL and h <= TOL and fresh: bad.append((c["seed"], "NEW WORDS ON WHAT IS RIGHT", sorted(fresh)[0][:150], who))
            if g > TOL and h > TOL and h < 9: still.append((g, c["seed"], "old off by " + q(h), "new by " + q(g), who))
            if h < 9 and off(b) > off(a) + TOL: bad.append((c["seed"], "FURTHER OFF at some node", q(off(a)), q(off(b)), who))
            if n: ng.append((max(abs(n[x] - b[x]) for x in c["nodes"]), c["seed"], who))
    for k, K in T.items(): print(f"{k:20}", dict(K))
    S = sum(T.values(), collections.Counter()); print("words:", words.most_common(8)); print("ways that part:", len(apart), "of these the new one further off by 0.1 mV:", [(q(x[1]), *x[2:]) for x in apart if x[1] > TOL][:5])
    for k in sorted(turned): L = sorted(turned[k], reverse=True); print(f"moved by {k}: {len(L)} asked, over 0.1 mV {sum(x[0] > TOL for x in L)}", [(q(x[0]), *x[1:]) for x in L[:2]])
    ng.sort(reverse=True); print(f"against ngspice 47's slow rise: {len(ng)}, over 0.1 mV {sum(x[0] > TOL for x in ng)}, greatest", [(q(x[0]), *x[1:]) for x in ng[:3]])
    for x in sorted(still, reverse=True)[:60]: print("STILL", *x[1:])
    for x in bad[:30]: print("BAD", *x)
    print(f"{S['judged']} judged of {count}: {S['right on both']} right on both, {S['MENDED']} mended, {S['still wrong']} still wrong, {S['MADE WRONG']} made wrong; {S['refused before']} of these refused before; {S['no point']} without a point, {S['no truth']} without a truth, {len(apart)} where the ways part; {timebad} runs in time not old's bytes"); red = bool(bad) or S["judged"] < float(os.environ.get("ENOUGH", .7)) * count; print("RED" if red else "green"); sys.exit(red)
