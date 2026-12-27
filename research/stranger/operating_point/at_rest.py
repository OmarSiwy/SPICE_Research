"""OLD=<circuit-spice> NEW=<circuit-spice> NG=<ngspice 47> [WIRES=1] at_rest.py <circuits> <first seed>: the circuits of island.py whose gate leaks or whose body is slow, where the two programs part:
does the level that each told stay for 100 s when a run in time starts from it? What leaves by millivolts was no operating point. island.py's rises are too short to say it for these.
With wires of milliohms (WIRES=1) the run itself wanders, by up to half a volt: what it says there is no truth."""
import collections, os, re, sys, concurrent.futures as F
import island as J
many, first = int(sys.argv[1]), int(sys.argv[2])
def ask(s):
    c = J.make(s)
    if c["kind"] not in J.LEAK and "leaks" not in c["said"] and "soi" not in c["said"]: return None
    t = c["op"]; a, b = J.run("OLD", t), J.run("NEW", t); N = c["nodes"]
    if not isinstance(b, dict): return s, c["said"], "none" if isinstance(a, dict) else "both none", a if isinstance(a, dict) else None, None, None, None, N
    if isinstance(a, dict) and max(abs(a[n] - b[n]) for n in N) < 1e-3: return s, c["said"], "same", 0, 0, 0, 0, N
    def drift(p):
        if not isinstance(p, dict): return None
        x = J.run("NEW", t.replace(".op\n", ".ic " + " ".join(f"{n}={v:.17g}" for n, v in p.items() if n[0] == "v") + "\n.tran 5 100 uic\n")); return max(abs(x[n] - p[n]) for n in N) if isinstance(x, dict) else -1
    said = [l for l in J.WORDS["NEW", t] if "no DC" in l or "no operating" in l]; return s, c["said"], "apart" if isinstance(a, dict) else "won", a, b, (drift(a), drift(b)), len(said), N
R = []
with F.ThreadPoolExecutor(14) as p: R = [r for r in p.map(ask, range(first, first + many)) if r]
print(first, collections.Counter(r[2] for r in R)); g = lambda p, N: [round(p[n], 4) for n in N] if isinstance(p, dict) else p
for r in R:
    if r[2] in ("apart", "won"): d = r[5]; print("  ", r[2], r[0], r[1][:46], "| main", g(r[3], r[7]), "| let-go", g(r[4], r[7]), "| in 100 s these move by", *["-" if x is None else "?" if x < 0 else "%.3g mV" % (1e3 * x) for x in d], "|", "warned" if r[6] else "SILENT")
    if r[2] == "none": print("  ", "LOST", r[0], r[1][:46], "| main", g(r[3], r[7]))
