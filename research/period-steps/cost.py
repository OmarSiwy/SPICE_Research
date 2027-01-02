"""cost.py <program> <label> [name parts]: instructions of .pss at 256 steps, before and now, less those of the deck with an .op in its place; and whether the bytes are the same."""
from judge import *
program, label = sys.argv[1], sys.argv[2]; parts = sys.argv[3:]
names = [n for n in C if not parts or any(p in n for p in parts)]
def count(p, text, tag):
    path = f"{M}/runs/{tag}"; os.makedirs(os.path.dirname(path), exist_ok=True); open(path + ".cir", "w").write("trial\n" + text + "\n.end\n")
    r = subprocess.run([os.environ["R"], "timeout", "170", os.environ["PERF"], "stat", "-x,", "-e", "instructions:u", "-o", path + ".perf", p, path + ".cir", "out=" + path + ".raw", "format=raw", "threads=1"], stdin=subprocess.DEVNULL, capture_output=True, text=True)
    i = next((float(l.split(",")[0]) for l in open(path + ".perf") if "instructions" in l and l[0].isdigit()), float("nan"))
    return i / 1e6, "NOT COMPLETE" not in r.stdout + r.stderr and r.returncode == 0
def one(n):
    tag = re.sub(r"[^a-zA-Z0-9]+", "_", n); out = []
    for w, p in (("before", os.environ["BASE"]), ("now", program)):
        o, _ = count(p, C[n][0] + ".op", f"{label}/{tag}_{w}_op"); i, ok = count(p, C[n][0] + f".pss {C[n][1]} 256", f"{label}/{tag}_{w}"); out.append((i - o, ok))
    same = ""
    a, b = (f"{M}/runs/{label}/{tag}_{w}.raw" for w in ("before", "now"))
    if os.path.exists(a) and os.path.exists(b): same = "same bytes" if open(a, "rb").read().split(b"\n", 2)[2] == open(b, "rb").read().split(b"\n", 2)[2] else ""
    return f"{n[:38]:38} {out[0][0]:9.1f} M{'' if out[0][1] else ' none'} {out[1][0]:9.1f} M{'' if out[1][1] else ' none'}  {out[1][0]/out[0][0]:.3f} {same}"
for l in many(names, one): print(l, flush=True)
