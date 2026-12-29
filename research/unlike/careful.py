"""careful.py <old> <new> <pairs> <deck>...: is the new program further from a careful run than the old one (docs/DECISIONS.md UC3)? Programs: two circuit-spice. Pairs at moved tolerances (scale 0.8 to 1.25 on reltol, vntol, abstol,
chgtol), error at each run's own points against the careful one, interpolated: rms and worst over the watched voltages. The careful run: tolerances a thousandth, or a hundredth where that
does not end, steps bounded; its own doubt is the same with steps twice as long."""
import array, bisect, concurrent.futures, math, os, re, statistics as st, subprocess, sys, tempfile
old, new, pairs, decks = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4:]
def value(x):
    m = re.match(r"([-+0-9.e]+?)(meg|[fpnumk])?s?$", x.lower()); return float(m[1]) * {"meg": 1e6, "f": 1e-15, "p": 1e-12, "n": 1e-9, "u": 1e-6, "m": 1e-3, "k": 1e3, None: 1}[m[2]]
def run(p, text, scale, longest=None):
    m = re.search(r"(?im)^\.tran\s+(.*)$", text); w = m[1].split(); step, stop = w[0], w[1]
    t = text[:m.start()] + f".tran {step} {stop}" + (f" 0 {longest!r}" if longest else "") + text[m.end():]
    t = re.sub(r"(?im)^\.end\s*$", f".options reltol={1e-3 * scale!r} vntol={1e-6 * scale!r} abstol={1e-12 * scale!r} chgtol={1e-14 * scale!r}\n.end", t)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        open(d + "/a.cir", "w").write(t)
        r = subprocess.run([p, d + "/a.cir", "threads=1", "format=raw", f"out={d}/o.raw"], capture_output=True, text=True, timeout=900)
        if r.returncode: return None
        b = open(d + "/o.raw", "rb").read()
    at = b.find(b"Binary:\n"); h = b[:at].decode(); nv = int(re.search(r"No\. Variables: *(\d+)", h)[1]); n = int(re.search(r"No\. Points: *(\d+)", h)[1])
    names = [l.split()[1].lower() for l in h.split("Variables:\n")[1].strip().split("\n")[:nv]]; v = array.array("d"); v.frombytes(b[at + 8:at + 8 + 8 * nv * n])
    return names, n, nv, v
def far(got, fine, watch):
    names, n, nv, v = got; fn, m, fv, f = fine; ft = f[0::fv]; tv = v[0::nv]; s, worst, count = 0.0, 0.0, 0
    where = []
    for t in tv:
        k = min(max(bisect.bisect_right(ft, t), 1), m - 1); d = ft[k] - ft[k - 1]; where.append((k, (t - ft[k - 1]) / d if d > 0 else 1.0))
    # Weighted by the time a point stands for, so that where a run puts its points does not weigh.
    dt = [((tv[min(i + 1, n - 1)] - tv[max(i - 1, 0)]) / 2) for i in range(n)]
    for name in watch:
        a, c = names.index(name), fn.index(name); one, two = v[a::nv], f[c::fv]
        for i, (k, r) in enumerate(where):
            e = one[i] - (two[k - 1] + (two[k] - two[k - 1]) * r); s += e * e * dt[i]; worst = max(worst, abs(e))
    return math.sqrt(s / (tv[-1] - tv[0]) / len(watch)), worst
pool = concurrent.futures.ThreadPoolExecutor(12)
for d in decks:
    text = open(d).read(); w = re.search(r"(?im)^\.tran\s+(.*)$", text)[1].split(); stop = value(w[1])
    base = run(old, text, 1.0)
    printed = re.findall(r"v\(\w+\)", " ".join(re.findall(r"(?im)^\.(?:print|save).*$", text)).lower())
    watch = [x for x in dict.fromkeys(printed) if x in base[0]] or [x for x in base[0] if x.startswith("v(")][:12]
    longest = stop / (12 * max(base[1], 200))
    for care in (1e-3, 1e-2):
        fine, doubt = pool.map(lambda h: run(old, text, care, h), (longest, 2 * longest))
        if fine and doubt: break
    if fine is None or doubt is None: print(os.path.basename(d), "no careful run"); continue
    own = far(doubt, fine, watch)
    scales = [math.exp(math.log(0.8) + (math.log(1.25) - math.log(0.8)) * k / (pairs - 1)) for k in range(pairs)]
    a = list(pool.map(lambda s: run(old, text, s), scales)); b = list(pool.map(lambda s: run(new, text, s), scales))
    both = [(far(x, fine, watch), far(y, fine, watch), x[1] == y[1]) for x, y in zip(a, b) if x and y]
    line = ("" if care == 1e-3 else "(careful at 1e-5) ") + f"{os.path.basename(d)[:-4]:20} {len(both)} pairs (refused {sum(x is None for x in a)}, {sum(y is None for y in b)}), same steps {sum(q[2] for q in both):2}, doubt {own[0] / st.median(q[0][0] for q in both):6.1%}"
    for i, what in ((0, "rms"), (1, "worst")):
        m = st.median(q[0][i] for q in both); diff = [100 * (q[1][i] - q[0][i]) / m for q in both]
        line += f" | {what} {m * 1e3:9.4g} mV, new less old {st.mean(diff):+7.3f}% +- {st.stdev(diff) / len(diff) ** .5:.3f}"
    print(line, flush=True)
