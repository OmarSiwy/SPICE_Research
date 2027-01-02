"""steps.py <name>=<program> <name>=<program>...: the same periods by several programs, one run each: error over the swing, points, what was told and instructions
(less the deck's with an .op in its place). Ten circuits with edges at 16 counts (counts.py), the fifteen and the rest of battery.py at 256, fresh.py at 128, 256 and 1,024."""
import collections, math, statistics
from judge import *
import fresh
ten = ["buck, BSIM4 switch", "buck, synchronous BSIM4", "boost, VDMOS", "boost, VDMOS, BSIM-like diode snubbed", "flyback, coupled coils", "charge pump, diodes", "class E", "sampling switch, 20 fF", "switched-capacitor resistor", "sample and hold, sine in"]
counts = (100, 128, 200, 250, 256, 300, 400, 500, 512, 600, 800, 1000, 1024, 1500, 2000, 2048)
progs = [a.split("=") for a in sys.argv[1:]]
def count(program, text, tag):
    path = f"{M}/runs/{tag}"; os.makedirs(os.path.dirname(path), exist_ok=True); open(path + ".cir", "w").write("trial\n" + text + "\n.end\n")
    if os.path.exists(path + ".raw"): os.unlink(path + ".raw")
    r = subprocess.run([os.environ["R"], "timeout", "300", os.environ["PERF"], "stat", "-x,", "-e", "instructions:u", "-o", path + ".perf", program, path + ".cir", "out=" + path + ".raw", "format=raw", "threads=1"], stdin=subprocess.DEVNULL, capture_output=True, text=True)
    return r.stdout + r.stderr, path + ".raw", next((float(l.split(",")[0]) for l in open(path + ".perf") if "instructions" in l and l[0].isdigit()), float("nan")) / 1e6
settled = dict(zip(fresh.F, many(list(fresh.F), fresh.settled)))
def deck(group, n): return (fresh.F if group == "fresh" else C)[n][:2]
def one(job):
    group, n, s, (name, program) = job; text, tone = deck(group, n); tag = f"steps/{name}_{group}_" + re.sub(r"[^a-zA-Z0-9]+", "_", n)
    if s == 0: return count(program, text + ".op", tag + "_op")[2]
    said, raw, work = count(program, text + f".pss {tone} {s}", f"{tag}_{s}")
    q = [q for q in (tables(raw) if os.path.exists(raw) else []) if "Steady" in q[0]]
    if not q or "NOT COMPLETE" in said: return None, 0, "", work
    t = settled[n] if group == "fresh" else truth(n)
    told = "t" if "steps half as long" in said or "not kept" in said else "u" if "could not be compared" in said else ""
    return (float("nan") if t is None else off(wave(q[0]), t[0])[0]), len(q[0][2]) - 1, told, work
asks = [("ten", n, s) for n in ten for s in counts] + [("more", n, 256) for n in C if n not in ten and not C[n][1].startswith("v(")] + [("fresh", n, s) for n in fresh.F for s in (128, 256, 1024)]
jobs = [(*a, tuple(p)) for a in asks for p in progs] + [(g, n, 0, tuple(progs[0])) for g, n in dict.fromkeys(a[:2] for a in asks)]
got = dict(zip(jobs, many(jobs, one))); first = progs[0][0]; ratios = collections.defaultdict(list); tally = collections.defaultdict(collections.Counter)
for g, n, s in asks:
    bare = got[g, n, 0, tuple(progs[0])]; line = []; base = got[g, n, s, tuple(progs[0])]
    for p in progs:
        e, points, told, work = got[g, n, s, tuple(p)]; work -= bare
        line.append(f"{'none' if e is None else f'{e:.1e}'}{told:1} {points:6} {work:8.1f}M")
        k = "none" if e is None else "no judge" if e != e else ("under 1%" if e < 1e-2 else "over 1%") + (" told" if told else ""); tally[g, p[0]][k] += 1
        if e is not None and base[0] is not None and base[1] != s:
            r = ratios[g, p[0]]; r.append((work / (base[3] - bare), points / base[1], e / base[0] if e == e and base[0] else None, e - base[0] if e == e else None, f"{n} {s}"))
    print(f"{g:5} {n[:36]:36} {s:5} ", " | ".join(line), flush=True)
geo = lambda v: math.exp(statistics.fmean(math.log(x) for x in v if x)) if v else float("nan")
for (g, p), r in ratios.items():
    worst = max(r, key=lambda x: x[0]); es = [x[2] for x in r if x[2]]
    print(f"{g:5} {p:6} of {len(r):3} not on equal steps: work {geo([x[0] for x in r]):.3f} (most {worst[0]:.2f}, {worst[4]}), points {geo([x[1] for x in r]):.3f}, error {geo(es):.3f}, median {statistics.median(es):.3f}; nearer {sum(x < .95 for x in es)}, farther {sum(x > 1.05 for x in es)};", dict(tally[g, p]), flush=True)
