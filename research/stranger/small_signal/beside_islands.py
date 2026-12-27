"""A stranger's look at rest-signals: .tf and .sens beside nodes that only capacitors hold, against another way to the same number in the same program.
rest_stranger.py <program> <old program> <how many> [first seed]
The oracles: .tf's gain is the .ac gain at 100 hertz (the .ac was there before and is not touched); its output resistance is the .ac volts of an ampere put into the output;
.sens to an element's value is the difference of two .op. What the old program answered must stay as it was."""
import collections, os, random, re, struct, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
NEW, OLD, N = sys.argv[1], sys.argv[2], int(sys.argv[3]); FIRST = int(sys.argv[4]) if len(sys.argv) > 4 else 0
CARDS = """.model n1 nmos(level=1 vto=0.5 kp=200u lambda=0.05 gamma=0.4 phi=0.7)
.model p1 pmos(level=1 vto=-0.5 kp=80u lambda=0.05)
.model n4 nmos(level=54 version=4.8 toxe=1.8n vth0=0.35 u0=0.03)
.model p4 pmos(level=54 version=4.8 toxe=1.8n vth0=-0.35 u0=0.01)
.model q1 npn(is=1e-16 bf=100 vaf=50)
.model d1 d(is=1e-15)
"""
def draw(seed):
    r = random.Random(seed); u = lambda a, b: 10 ** r.uniform(a, b); L = []; kind = r.choice(["ladder", "stage", "two", "wire", "bipolar"])
    L.append(f"vdd vdd 0 {r.uniform(1, 2.5):.4g}"); L.append(f"vin in 0 {r.uniform(0.2, 1.5):.4g}")
    v = r.choice("14"); w = lambda: f"w={u(-6.3, -5):.4g} l={r.choice([0.18, 0.5, 1])}u"
    if kind == "ladder":
        L += [f"ra in a {u(2, 5):.4g}", f"ca a f {u(-14, -11):.4g}", f"cb f 0 {u(-14, -11):.4g}", f"rf f h {u(0, 6):.4g}", f"cc h vdd {u(-14, -11):.4g}", f"rb a out {u(2, 5):.4g}", f"rl out 0 {u(2, 5):.4g}", f"g1 out 0 h 0 {u(-5, -3):.4g}"]
    elif kind == "stage":
        L += [f"c1 in g {u(-14, -12):.4g}", f"c2 g 0 {u(-15, -12):.4g}", f"m1 out g 0 0 n{v} {w()}", f"rl vdd out {u(3, 5):.4g}"]
        if r.random() < .5: L.append(f"c3 g out {u(-16, -13):.4g}")
    elif kind == "two":
        L += [f"c1 in g {u(-14, -12):.4g}", f"c2 g vdd {u(-15, -12):.4g}", f"m1 x g 0 0 n{v} {w()}", f"r1 vdd x {u(3, 5):.4g}", f"m2 out x vdd vdd p{v} {w()}", f"rl out 0 {u(3, 5):.4g}"]
    elif kind == "wire":
        L += [f"c1 in g {u(-14, -12):.4g}", f"rw g gg {u(0, 4):.4g}", f"c2 gg 0 {u(-15, -12):.4g}", f"m1 out g 0 0 n{v} {w()}", f"m2 out gg 0 0 n{v} {w()}", f"rl vdd out {u(3, 5):.4g}"]
    else:
        L += [f"r0 in b {u(4, 6):.4g}", f"q1 out b 0 q1", f"rl vdd out {u(3, 5):.4g}", f"cx out f {u(-14, -11):.4g}", f"cy f 0 {u(-14, -11):.4g}", f"e1 k 0 f 0 {r.uniform(1, 10):.4g}", "rk k 0 1000"]
    return kind, L
def raw(path):
    t = open(path, "rb").read(); out = []; at = 0
    while (b := t.find(b"Binary:\n", at)) >= 0:
        h = t[at:b].decode(); nv = int(re.search(r"No\. Variables: *(\d+)", h)[1]); np = int(re.search(r"No\. Points: *(\d+)", h)[1]); cx = "complex" in re.search(r"Flags: *(.*)", h)[1]
        names = [l.split()[1].lower() for l in h.split("Variables:\n")[1].strip().split("\n")[:nv]]; n = nv * np * (2 if cx else 1); v = struct.unpack("<%dd" % n, t[b + 8:b + 8 + 8 * n]); at = b + 8 + 8 * n
        out.append({m: (v[2 * i] if cx else v[i]) for i, m in enumerate(names)})
    return out
def run(program, lines, cards):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        open(d + "/a.cir", "w").write("t\n" + "\n".join(lines) + "\n" + CARDS + ".option gmin=1e-15 reltol=1e-7 vntol=1e-10 abstol=1e-15\n" + cards + "\n.end\n")
        p = subprocess.run([program, "a.cir", "format=raw", "out=o.raw", "threads=1"], cwd=d, capture_output=True, text=True, timeout=60)
        try: return p.returncode, raw(d + "/o.raw") if os.path.exists(d + "/o.raw") else [], p.stderr
        except Exception as e: return p.returncode, [], p.stderr + str(e)
def judge(seed):
    kind, L = draw(seed); out = []
    a, tf, said = run(NEW, L, ".tf v(out) vin"); b, old, _ = run(OLD, L, ".tf v(out) vin")
    acl = [l + " ac 1" if l.startswith("vin ") else l for l in L]; c, ac, _ = run(NEW, acl, ".ac lin 1 100 100")
    d, zo, _ = run(NEW, L + ["iz 0 out dc 0 ac 1"], ".ac lin 1 100 100")
    if a == 0 and tf and c == 0 and ac and d == 0 and zo:
        g = tf[0].get("transfer_function"); z = next((x for n, x in tf[0].items() if "output_impedance" in n), None); G, Z = ac[0]["v(out)"], zo[0]["v(out)"]
        out.append(("tf gain", "right" if abs(g - G) <= 1e-4 * abs(G) + 1e-9 else "WRONG", g, G)); out.append(("tf out", "right" if abs(z - Z) <= 1e-4 * abs(Z) + 1e-6 else "WRONG", z, Z))
        if b == 0 and old: out.append(("tf old", "same" if all(abs(x - old[0].get(n, 1e99)) <= 1e-9 * abs(x) or x != x or abs(x) == float("inf") for n, x in tf[0].items()) else "MOVED", 0, 0))
        else: out.append(("tf old", "was refused", 0, 0))
    else: out.append(("tf", "no answer" + (" as before" if b else ", WAS THERE"), a, said.strip().split("\n")[-1][:110]))
    e, se, saids = run(NEW, L, ".sens v(out)"); f, seo, _ = run(OLD, L, ".sens v(out)")
    if e == 0 and se:
        r = random.Random(seed + 7); picks = [i for i, l in enumerate(L) if l[0] in "rcgv" and l.split()[0] in " ".join(se[0])]
        for i in r.sample(picks, min(2, len(picks))):
            w = L[i].split(); k = {"r": 3, "c": 3, "v": 3, "g": 5}[w[0][0]]; x = float(w[k]); h = 1e-4 * abs(x); v = []
            for s in (1, -1):
                q = list(w); q[k] = repr(x + s * h); _, o, _ = run(NEW, L[:i] + [" ".join(q)] + L[i + 1:], ".op"); v.append(o[0]["v(out)"] if o else None)
            if None in v: continue
            D = (v[0] - v[1]) / (2 * h); names = [n for n in se[0] if re.fullmatch(r"(v\()?" + re.escape(w[0]) + r"\)?(_?:?(dc|r|c|g|gain|value|capacitance|resistance))?", n)]
            if not names: out.append(("sens", "no name", w[0], list(se[0])[:4])); continue
            S = se[0][names[0]]; out.append(("sens", "right" if abs(S - D) * abs(x) <= 1e-3 * abs(D * x) + 3e-7 else "WRONG", (L[i], S), D))
        out.append(("sens old", "was refused" if f or not seo else "was there", 0, 0))
    else: out.append(("sens", "no answer" + (" as before" if f else ", WAS THERE"), e, saids.strip().split("\n")[-1][:110]))
    return seed, kind, out
count = collections.Counter(); shown = collections.Counter()
with ThreadPoolExecutor(8) as pool:
    for seed, kind, out in pool.map(judge, range(FIRST, FIRST + N)):
        for what, verdict, x, y in out:
            count[what, verdict] += 1
            if verdict not in ("right", "same", "was refused", "was there") and shown[what, verdict] < 6: shown[what, verdict] += 1; print(seed, kind, what, verdict, x, y)
for k, n in sorted(count.items()): print(f"{k[0]:9} {k[1]:24} {n}")
