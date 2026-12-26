"""corpus7.py <sprack> <circuit-spice> <corpus/tests/netlist> <out.tsv> [from]: each deck run by circuit-spice as it is and
as SPRack writes it for ESpice; what SPRack said, and whether the two answers are one."""
import json, os, re, subprocess, sys, tempfile, shutil
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
SPRACK, CS, ROOT, OUT = sys.argv[1:5]
FORCE = sys.argv[5] if len(sys.argv) > 5 else None
import struct

def raw(path):
    data, at, out = open(path, "rb").read(), 0, []
    while (s := data.find(b"Plotname:", at)) >= 0:
        v = data.index(b"\nVariables:", s); head = data[s:v].decode(errors="replace")
        n, p = int(re.search(r"No. Variables:\s*(\d+)", head)[1]), int(re.search(r"No. Points:\s*(\d+)", head)[1])
        w = n * (2 if "complex" in head else 1); b = data.index(b"Binary:\n", v)
        names = [l.strip("\t").split("\t")[1] for l in data[v + 11:b].decode(errors="replace").strip("\n").splitlines() if l.strip()]
        b += 8; vals = struct.unpack(f"<{w * p}d", data[b:b + 8 * w * p])
        out.append((head.splitlines()[0][10:].strip(), names, w, n, [vals[k * w:(k + 1) * w] for k in range(p)])); at = b + 8 * w * p
    return out

def run(deck_dir, text):
    d = tempfile.mkdtemp()
    try:
        for e in os.listdir(deck_dir): os.symlink(os.path.join(deck_dir, e), os.path.join(d, e))
        with open(os.path.join(d, "zz_deck.sp"), "w") as f: f.write(text)
        try: p = subprocess.run([CS, "zz_deck.sp", "out=zz_out.raw", "format=raw", "threads=1"], cwd=d, capture_output=True, timeout=300, stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired: return "time", "", [], {}
        out, err = p.stdout.decode(errors="replace"), p.stderr.decode(errors="replace")
        r = os.path.join(d, "zz_out.raw")
        plots = raw(r) if os.path.exists(r) and os.path.getsize(r) else []
        found = {m[1]: float(m[2]) for m in re.finditer(r"^(\S+)\s+=\s+(\S+)", out, re.M) if re.fullmatch(r"[-+0-9.e]+|nan|inf|-inf", m[2])}
        return p.returncode, err + out, plots, found
    finally: shutil.rmtree(d, ignore_errors=True)

def refusal(said):
    m = re.search(r"refused: (.*)", said)
    if m: return re.sub(r"'[^']*'|-?[\d.]+(e-?\d+)?", "*", m[1])[:80]
    m = re.search(r"NOT COMPLETE", said)
    return "NOT COMPLETE" if m else said.strip()[-60:]

def sample(tab, axis, x, c, w, n):
    import bisect
    k = min(max(bisect.bisect_right(axis, x), 1), len(axis) - 1); a, b = axis[k - 1], axis[k]
    ya, yb = tab[k - 1][c], tab[k][c]
    return yb if a == b else ya + (x - a) / (b - a) * (yb - ya)

def compare(a, b, ma, mb):
    """'' where they are one, else how far they differ and where."""
    if len(a) != len(b): return 9e9, f"{len(a)} plots and {len(b)}: {[p[0] for p in a][:4]} {[p[0] for p in b][:4]}"
    worst = (0.0, "")
    for (ta, na, wa, n, ra), (tb, nb, wb, m, rb) in zip(a, b):
        la, lb = [x.lower() for x in na], [x.lower() for x in nb]
        missing = [x for x in la if x not in lb]
        if missing: return 9e9, f"{ta}: no {missing[:3]} (has {lb[:6]})"
        if wa // n != wb // m: return 9e9, f"{ta}: real and complex"
        k = wa // n
        same_rows = len(ra) == len(rb) and (len(ra) == 1 or all(abs(x[0] - y[0]) <= 1e-9 * abs(x[0]) for x, y in zip(ra, rb)))
        for c, name in enumerate(la):
            j = lb.index(name)
            for part in range(k):
                ca = [r[c * k + part] for r in ra]
                if same_rows: cb = [r[j * k + part] for r in rb]
                elif len(rb) > 1 and len(ra) > 1:
                    axis = [r[0] for r in rb]
                    if any(y < x for x, y in zip(axis, axis[1:])): return 9e9, f"{ta}: {len(ra)} rows and {len(rb)}"
                    cb = [sample(rb, axis, r[0], j * k + part, wb, m) for r in ra]
                else: return 9e9, f"{ta}: {len(ra)} rows and {len(rb)}"
                big = max([abs(x) for x in ca if x == x] + [abs(x) for x in cb if x == x] + [1e-12 if name.startswith("i(") else 1e-9])
                for x, y in zip(ca, cb):
                    if (x != x) != (y != y): return 9e9, f"{ta}: {name} nan"
                    if x == x and abs(x - y) / big > worst[0]: worst = (abs(x - y) / big, f"{ta}: {name} {x:.6g} {y:.6g}{'' if same_rows else ' (other time points)'}")
    for name, x in ma.items():
        if name not in mb: return 9e9, f"no measurement {name}"
        y = mb[name]
        if x == x and y == y and abs(x - y) > worst[0] * max(abs(x), abs(y), 1e-30): worst = (abs(x - y) / max(abs(x), abs(y)), f"measure {name} {x:.6g} {y:.6g}")
    return worst

def one(path):
    rel = os.path.relpath(path, ROOT)
    text = open(path, encoding="utf-8", errors="replace").read()
    try: want = json.load(open(path[:-3] + ".expected.json"))
    except Exception: want = {}
    frm = FORCE or want.get("tokenizer") or ("hspice" if rel.startswith("hspice/") else "ngspice")
    s0, said0, p0, m0 = run(os.path.dirname(path), text)
    if len(text) > 3000000: return rel, frm, "large", "", "", "", ""
    t = subprocess.run([SPRACK, "translate", "--from", frm, "--to", "espice"], input=text.encode(), capture_output=True, timeout=300)
    report = t.stderr.decode(errors="replace").splitlines(); out = t.stdout.decode(errors="replace")
    errors = [l for l in report if l.startswith("error")]; warns = [l for l in report if l.startswith("warning")]
    unread = [l for l in errors if "[untranslated]" in l]
    s1, said1, p1, m1 = run(os.path.dirname(path), out)
    o = "runs" if s0 == 0 else "time" if s0 == "time" else "refused" if s0 == 2 else "not complete"
    n = "runs" if s1 == 0 else "time" if s1 == "time" else "refused" if s1 == 2 else "not complete"
    far, where = compare(p0, p1, m0, m1) if s0 == 0 and s1 == 0 else (0, "")
    verdict = ("same" if far == 0 else "same to 1e-6" if far <= 1e-6 else "same to 1e-3" if far <= 1e-3 else "other") if s0 == 0 and s1 == 0 else ""
    sp = "unread" if unread else "error" if errors else "warned" if warns else "clean"
    why = (errors or [""])[0]
    return rel, frm, sp, o, n, verdict, f"{far:.3g} {where}" if verdict not in ("", "same") else "", refusal(said0) if o != "runs" else "", refusal(said1) if n != "runs" else "", " || ".join(errors)[:1500], " || ".join(warns)[:600]

decks = sorted(os.path.join(d, f) for d, _, fs in os.walk(ROOT) for f in fs if f.endswith(".sp"))
def safe(p):
    try: return one(p)
    except Exception as e: return os.path.relpath(p, ROOT), "", "FAIL", "", "", "", f"{type(e).__name__}: {e}"
with ThreadPoolExecutor(8) as pool, open(OUT, "w") as f:
    rows = []
    for r in pool.map(safe, decks):
        r = list(map(str, r)) + [""] * (11 - len(r)); rows.append(r); f.write("\t".join(x.replace("\t", " ").replace("\n", " ") for x in r) + "\n")
print(Counter((r[2], r[3], r[4], r[5]) for r in rows).most_common())
