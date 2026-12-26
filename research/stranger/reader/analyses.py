"""Drawn circuits under every small-signal, periodic and noise card with drawn settings, several cards in a deck, steps and temperatures over them: two programs byte by byte (values, words, exit). OURS=<circuit-spice> BEFORE=<circuit-spice> analyses.py <draws>"""
import collections, os, random, re, sys; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import edges, resource, subprocess, tempfile
from concurrent.futures import ThreadPoolExecutor
def deck(s):
    r = random.Random(f"analyses {s}"); u = lambda a, b: f"{10 ** r.uniform(a, b):.4g}"; mos = r.choice(("level=1 vto=0.5 kp=200u lambda=0.1 kf=1e-26 tox=5n cgso=.2n cgdo=.2n", "level=14 version=4.8.2 toxe=2n fnoimod=1", "level=8 version=3.3.0 tox=5n", "level=3 vto=.5 kp=150u tox=5n theta=.1")); L = [f"draw {s}", f"vin in 0 dc {r.uniform(.5, .9):.3g} ac 1 sin({r.uniform(.5, .9):.3g} {u(-3, -1)} 10meg)", "vdd vdd 0 1.8", f".model n nmos {mos}", ".model d d is=1e-14 rs=5 cjo=1p kf=1e-16", ".model q npn is=1e-16 bf=100 rb=50 cje=1p cjc=.5p tf=10p kf=1e-15"]
    kind = r.choice(("rc", "mos", "bjt", "diode", "ladder", "lc", "gain")); out = "out"
    if kind == "rc": L += [f"r1 in out {u(2, 5)}", f"c1 out 0 {u(-13, -9)}", f"r2 out 0 {u(3, 6)}"]
    elif kind == "mos": L += [f"r1 in g {u(1, 4)}", f"m1 out g 0 0 n w={r.randint(1, 20)}u l=1u", f"rd vdd out {u(3, 4.5)}", f"c1 out 0 {u(-14, -11)}", f"cf g out {u(-15, -12)}"]
    elif kind == "bjt": L += [f"r1 in b {u(2, 4)}", "q1 out b e q", f"re e 0 {u(1, 3)}", f"rc vdd out {u(2, 4)}", f"c1 out 0 {u(-13, -10)}"]
    elif kind == "diode": L += [f"r1 in out {u(2, 4)}", "d1 out 0 d", f"c1 out 0 {u(-13, -10)}"]
    elif kind == "ladder":
        a = "in"
        for k in range(r.randint(3, 8)): L += [f"r{k} {a} n{k} {u(2, 4)}", f"c{k} n{k} 0 {u(-13, -11)}"]; a = f"n{k}"
        L += [f"rl {a} out 1k", "co out 0 1p", "ro out 0 100k"]
    elif kind == "lc": L += [f"r1 in a {u(0, 2)}", f"l1 a out {u(-9, -6)}", f"c1 out 0 {u(-13, -10)}", f"r2 out 0 {u(2, 5)}"]
    else: L += ["r1 in a 1k", "c1 a 0 1p", f"e1 b 0 a 0 {u(0, 2)}", "r2 b out 1k", "c2 out 0 1p", f"g1 out 0 a 0 {u(-5, -3)}", "ro out 0 10k"]
    way = lambda: r.choice((f"dec {r.randint(1, 4)}", f"lin {r.randint(1, 5)}", f"oct {r.randint(1, 2)}")); band = lambda: f"{u(1, 4)} {u(5, 9)}"; o = r.choice(("v(out)", "v(out,in)", "V(OUT)", "v(in)", "i(vdd)")); cards = []
    for _ in range(r.randint(1, 3)):
        cards.append(r.choice((f".ac {way()} {band()}", f".noise v(out{r.choice(('', ',in'))}) vin {way()} {band()}{r.choice(('', '', ' 1', ' 2'))}", f".tf {o} vin", f".sens {r.choice(('v(out)', 'v(out)', 'i(vdd)'))}", f".pz in 0 out 0 {r.choice(('vol', 'vol', 'vol', 'cur'))} {r.choice(('pz', 'pol', 'zer'))}", ".pz", ".pz v(out) vin", ".op", f".dc vin 0 1 {r.choice(('.25', '.5'))}", f".dc temp 0 100 {r.choice((25, 50))}",
            f".pss 10meg {r.choice(('', 64, 128, 256))}", f".pac 10meg {way()} {u(1, 4)} {u(4.1, 6.5)}{r.choice(('', ' 1', ' 3'))}", f".pnoise v(out) vin {way()} {u(1, 4)} {u(4.1, 6.5)} 10meg", ".op\n.mc 3 .05", f".hb 10meg {r.choice(('', 4, 8, 16))}", f".hb 10meg 8\n.hbac {way()} {band()}", f".hb 10meg 8\n.hbnoise v(out) vin {way()} {band()}", f".tran 1n {r.choice((20, 100, 300))}n{r.choice(('', '', ' 10n', ' 0 .5n', ' uic'))}", f".tran 1n 100n\n.trannoise v(out){r.choice(('', ' time=50n', ' time=10n'))}", ".tran 1n 1u\n.four 10meg v(out)", ".tran 1n 1u\n.fft v(out) np=128")))
    if r.random() < .2: L = [l.replace("vin in 0", "vin in 0") for l in L] + ["vp1 p1 0 dc 0 ac 1 portnum 1 z0 50", "vp2 p2 0 dc 0 ac 0 portnum 2 z0 75", "rp1 p1 in2 10", "cp in2 0 1p", "rp2 in2 p2 20"]; cards.append(f".sp {way()} 1meg 1g")
    o = [f"reltol={u(-6, -3)}", f"abstol={u(-14, -11)}", f"vntol={u(-8, -5)}", f"temp={r.choice((-40, 0, 85, 125))}", f"tnom={r.choice((25, 27, 50))}", f"gmin={u(-14, -10)}", "method=gear", "method=trap", f"trtol={r.choice((1, 3, 7))}", f"itl1={r.choice((1, 3, 200))}", f"itl4={r.choice((3, 50))}", f"chgtol={u(-16, -13)}", "sparse", "klu", f"pivtol={u(-14, -10)}", f"pivrel={u(-4, -1)}", "noopiter", "gminsteps=5", "srcsteps=5", "savecurrents", "numdgt=9", "rshunt=1e12", "cshunt=1e-15", "bypass=1", "interp", "autostop", "foo=2"]
    if r.random() < .6: cards.insert(0, ".option " + " ".join(r.sample(o, r.randint(1, 4))))
    if r.random() < .3: cards.append(r.choice((".step param p 1 3 1", ".step temp 0 100 50", ".step vdd 1.5 1.8 .3", ".temp 0 50", ".temp 100")))
    if r.random() < .3: cards.append(r.choice((".save v(out)", ".save v(out) i(vin)", ".save onoise_spectrum", ".print ac vdb(out) vp(out)", ".print noise onoise inoise", ".save @m1[gm] v(out)", ".meas ac x max vdb(out)", ".meas tran y avg v(out)", ".save s_1_1 z_1_1")))
    return "\n".join(L + ["rp out 0 '1e6*p'", ".param p=1"] + cards + [".end", ""])
def run(p, text, form):
    def bound(): resource.setrlimit(resource.RLIMIT_CPU, (20, 20))
    with tempfile.TemporaryDirectory(dir="/dev/shm") as f:
        open(f + "/d.sp", "w").write(text); q = subprocess.run([p, "d.sp", "out=o.data", "format=" + form, "threads=" + os.environ.get("THREADS", "1")], cwd=f, capture_output=True, preexec_fn=bound)
        return ("late",) if q.returncode in (-9, -24) else (q.returncode, re.sub(rb"(?m)^(about|between|up to) .*$", b"", q.stdout), q.stderr, {n: open(f"{f}/{n}", "rb").read() for n in sorted(os.listdir(f)) if n != "d.sp"})
if __name__ == "__main__":
    c = collections.Counter(); per = collections.Counter(); bad = 0
    def one(s): t = deck(s); form = random.Random(s).choice(("csv", "csv", "raw", "ascii", "touchstone")); return s, t, run(edges.P[0], t, form), run(edges.P[1], t, form)
    with ThreadPoolExecutor(8) as pool:
        for s, t, a, b in pool.map(one, range(int(sys.argv[1]))):
            c[{0: "whole", 1: "not complete", 2: "refused"}.get(b[0], str(b[0]))] += 1
            for w in set(re.findall(r"(?m)^\.(\w+)", t)): per[w, b[0]] += 1
            if a != b:
                bad += 1
                if bad < 12: print(f"OTHER draw {s}: BEFORE {b[0]}, OURS {a[0]}; {[l for l in (a[1] + a[2]).decode(errors='replace').split(chr(10)) if l not in (b[1] + b[2]).decode(errors='replace').split(chr(10))][:3] if len(a) > 1 and len(b) > 1 else ''}"); open(f"{os.environ.get('KEEP', tempfile.gettempdir())}/analyses-{s}.sp", "w").write(t)
    print(f"{sys.argv[1]} drawn circuits: {bad} different; BEFORE:", dict(c)); print("   whole by card:", {w: n for (w, e), n in sorted(per.items()) if e == 0})
    sys.exit(bad > 0)
