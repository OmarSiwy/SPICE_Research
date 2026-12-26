"""What of final.py needs no simulator: every deck rewritten, a raw file read, two waveforms laid over each other. Oracle: by hand."""
import math, os, struct, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import final
bad = 0
for row, r in final.ROWS.items():
    t = final.deck_of(r[1], " klu acct"); cards = [l for l in t.split("\n") if l[:5].lower() in (".tran", ".op", ".opti", ".save", ".end", ".cont", ".endc")]
    assert t.endswith(".end\n") and ".control" not in t and t.count("\n.save ") == 1 and t.count("\n.options") == 1 and "\n.options" not in final.deck_of(r[1]), row
    print(f"{row:16} {[c[:34] for c in cards]}")
every = final.circuits(); kinds = {}
for name, (deck, *_) in every.items():
    try: t = final.deck_of(deck)
    except SystemExit: bad += 1; continue
    k = next(l.split()[0] for l in t.split("\n") if l.startswith((".tran", ".op", ".ac", ".dc", ".noise"))); kinds[k] = kinds.get(k, 0) + 1
print(len(every), "decks of the table rewritten,", bad, "not;", kinds)
def write(path, names, rows, flags="real"):
    open(path, "wb").write(f"Title: t\nPlotname: x\nFlags: {flags}\nNo. Variables: {len(names)}\nNo. Points: {len(rows)}\nVariables:\n".encode() + b"".join(f"\t{k}\t{n}\tvoltage\n".encode() for k, n in enumerate(names)) + b"Binary:\n" + b"".join(struct.pack(f"<{len(r)}d", *r) for r in rows))
with tempfile.TemporaryDirectory() as d:
    write(d + "/a", ["time", "v(x)"], [(0, 0), (1, 1), (2, 0)]); write(d + "/b", ["time", "V(X)", "v(y)"], [(0, 0, 9), (0.5, 0.4, 9), (2, 0, 9)])
    a, b = final.raw(d + "/a"), final.raw(d + "/b"); assert a["v(x)"] == (0, 1, 0)
    # b is 0.4 at 0.5 and falls straight to 0 at 2: at 1 it has 0.8/3, and a 1. The swing is 1. At the four times they are 0, 0.1, 2.2/3 and 0 apart.
    square, worst = final.apart(a, b); assert abs(worst - 2.2 / 3) < 1e-12 and abs(square - math.sqrt((0.1 ** 2 + (2.2 / 3) ** 2) / 4)) < 1e-12; assert final.apart(a, a) == (0, 0)
    write(d + "/c", ["frequency", "v(x)"], [(1, 0, 3, 4), (2, 0, 0, 1)], "complex"); c = final.raw(d + "/c"); assert c["v(x)"] == (3 + 4j, 1j) and final.apart(c, c) == (0, 0)
    write(d + "/o", ["v(x)"], [(2.0,)]); write(d + "/p", ["v(x)"], [(2.002,)]); assert abs(final.apart(final.raw(d + "/o"), final.raw(d + "/p"))[0] - 0.002) < 1e-9  # volts
    assert final.apart(a, {"time": (0,), "onoise": (1,)}) is None
    # A sweep: 0, 1, 2 against 0, 1.1, 2 over a swing of 2: once 0.05 in three rows. Complex: the imaginary part alone is off, by 0.3 of its swing of 3 in one row of two.
    square, worst = final.apart({"sweep": (0, 1, 2), "v(x)": (0, 1, 2)}, {"sweep": (0, 1, 2), "v(x)": (0, 1.1, 2)}); assert abs(worst - 0.05) < 1e-12 and abs(square - 0.05 / math.sqrt(3)) < 1e-12
    square, worst = final.apart(c, c | {"v(x)": (3 + 4.9j, 1j)}); assert abs(worst - 0.3) < 1e-12 and abs(square - 0.3 / math.sqrt(2)) < 1e-12
print("raw files and distances as worked by hand")
def refused(deck, answer):
    try: final.whole("t", deck, answer)
    except SystemExit as e: return str(e)
D = ".tran 1e-9 2e-9\n.save v(x)\n"; long = {"time": tuple(2e-9 * k / 20 for k in range(21)), "v(x)": (0,) * 21}
assert final.whole("t", D, long) == 21 and refused(D, long | {"time": long["time"][:-1] + (1.9e-9,)}) and refused(D, {"time": (0, 2e-9), "v(x)": (0, 0)}) and refused(D.replace("v(x)", "v(x) v(y)"), long)
assert final.whole("t", ".op\n.save v(x)\n", {"v(x)": (1,)}) == 1 and refused(".op\n.save v(x)\n", {"v(x)": ()})
# The table: a row that ran twice counts by its second run, and one whose last word is not ALONE is void.
with tempfile.TemporaryDirectory() as d:
    final.KEPT = d + "/k"; import io, contextlib, json
    def line(**k): open(final.KEPT, "a").write(json.dumps(k) + "\n")
    for run, seconds, word in ((1, 9.0, "exit 0 DISTURBED on 0-15"), (2, 2.0, "exit 0 ALONE on 0-15")):
        for way, t in (("t1", seconds), ("n1", 10.0)): line(row="logic_10k", way=way, turn=0, run=run, seconds=t, own=None if way == "t1" else 9.5, cores=1)
        line(row="logic_10k", verdict=word)
    line(row="pll", way="t1", turn=0, run=3, seconds=1.0, own=None, cores=1); line(row="pll", verdict="exit 1 a fault")
    said = io.StringIO()
    with contextlib.redirect_stdout(said): final.table()
    assert "on 1: 5.0 times" in said.getvalue() and "9.000" not in said.getvalue() and "VOID: exit 1" in said.getvalue(), said.getvalue()
print("lengths refused, a second run counts alone, a fault is void")
