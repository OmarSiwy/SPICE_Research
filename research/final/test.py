"""What of final.py needs no simulator: every deck rewritten, a raw file read, an answer held against a careful run, the race of the settings by a stand-in for the programs, and the table. Oracle: by hand."""
import contextlib, io, json, os, shutil, struct, subprocess, sys, tempfile, time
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
    write(d + "/c", ["frequency", "v(x)"], [(1, 0, 3, 4), (2, 0, 0, 1)], "complex"); c = final.raw(d + "/c"); assert c["v(x)"] == (3 + 4j, 1j)
    def deck(name, analysis, words): open(d + "/" + name, "w").write(f"t\n.control\n{analysis}\nwrdata x.data {words}\n.endc\n.end\n"); return d + "/" + name
    # An answer's rows are the careful runs': the scale, then the deck's words in its order, a complex node by its parts; an operating point has no scale.
    ac, tran, op = deck("ac", "ac dec 1 1 2", "vi(x) vr(x)"), deck("tr", "tran 0.1 2", "v(x)"), deck("op", "op", "v(y) v(x)")
    assert final.rows_of(ac, c) == [[1, 4, 3], [2, 1, 0]] and final.rows_of(op, {"v(x)": (1,), "v(y)": (2,)}) == [[0, 2, 1]] and final.rows_of(tran, a) == [[0, 0], [1, 1], [2, 0]]
    # The careful run falls from 1 to 0 in 2 s. An answer 0.02 lower throughout is 0.02 off in both measures; points crowded where it is right do not make it better; one that stops half way has no error and is wrong.
    final.OUT = d; os.makedirs(d + "/careful"); json.dump({"rows": [[0, 1], [1, 0.5], [2, 0]], "agree": 4e-4}, open(d + "/careful/logic_10k.json", "w"))
    low = final.judged("logic_10k", tran, {"time": (0, 1, 2), "v(x)": (0.98, 0.48, -0.02)}); assert all(abs(e - 0.02) < 1e-9 for e in low["error"]) and abs(low["swing"]) < 1e-9
    bent = lambda more: final.judged("logic_10k", tran, {"time": (0, *more, 1, 1.5, 2), "v(x)": (1, *(1 - t / 2 for t in more), 0.5, 0.45, 0)})["error"][1]
    assert abs(bent(()) - bent([k / 1e3 for k in range(1, 999)])) < 1e-9 and bent(()) > 0.05
    half = final.judged("logic_10k", tran, {"time": (0, 1), "v(x)": (1, 0.5)}); fine = final.judged("logic_10k", tran, {"time": (0, 1, 2), "v(x)": (1, 0.5, 0)})
    assert half["error"] is None and final.wrong(half, None) and final.wrong(low, fine) and not final.wrong(fine, low) and not final.wrong(low, {"error": [0.011, 0.011], "swing": 0})
    json.dump({"rows": [[0, 1], [1, 0.5], [2, 0]], "agree": 6e-4}, open(d + "/careful/pll.json", "w")); assert final.judged("pll", tran, a) is None  # the two careful runs lie over a tenth of 0.5% apart: no judge
    # A delay by hand: x falls through its middle, 0.5, at 1 s; y rises through its own at 3 s: 2 s. An answer whose x crosses at 1.1 and y at 3.2 is late by a twentieth; one whose y never gets there has none; z hardly moves and is not asked.
    fine_ = [[0, 1, 0, 0.5], [1, 0.5, 0, 0.51], [2, 0, 0, 0.5], [4, 0, 1, 0.5]]; off, delay = final.late([[0, 1, 0, 0.5], [2.2, 0, 0, 0.5], [4.2, 0, 1, 0.5]], fine_)
    assert abs(off - 0.05) < 1e-12 and delay == 2 and final.late([[0, 1, 0, 0], [4, 0, 0.4, 0]], fine_) is None and final.late(fine_, [[0, 1], [1, 0]]) is None
    assert not final.wrong(None, fine) and final.judged("drawn_10k", tran, a) is None and final.wrong({"error": [0, 0], "swing": 0.2}, fine) and not final.wrong({"error": [0, 0], "swing": 0.2}, {"error": [0, 0], "swing": 0.3})
print("raw files and distances as worked by hand")
def refused(deck, answer):
    try: final.whole("t", deck, answer)
    except SystemExit as e: return str(e)
D = ".tran 1e-9 2e-9\n.save v(x)\n"; long = {"time": tuple(2e-9 * k / 20 for k in range(21)), "v(x)": (0,) * 21}
assert final.whole("t", D, long) == 21 and refused(D, long | {"time": long["time"][:-1] + (1.9e-9,)}) and refused(D, {"time": (0, 2e-9), "v(x)": (0, 0)}) and refused(D.replace("v(x)", "v(x) v(y)"), long)
assert final.whole("t", ".op\n.save v(x)\n", {"v(x)": (1,)}) == 1 and refused(".op\n.save v(x)\n", {"v(x)": ()})
# The table: a row that ran twice counts by its second run, and one that did not end is void.
with tempfile.TemporaryDirectory() as d:
    final.KEPT, final.OUT = d + "/k", d
    def line(**k): open(final.KEPT, "a").write(json.dumps(k) + "\n")
    for run, seconds, word in ((1, 9.0, "exit 1"), (2, 2.0, "exit 0")):
        for way, t in (("t1", seconds), ("n1", 10.0)): line(row="logic_10k", way=way, turn=0, run=run, seconds=t, own=None if way == "t1" else 9.5, cores=1)
        line(row="logic_10k", way="n4", turn=0, run=run, seconds=8.0, own=7.5, cores=3); line(row="logic_10k", way="n4", turn=1, run=run, seconds=13.0, own=None, cores=0, over=True)
        line(row="logic_10k", way="d4", turn=0, run=run, seconds=0.5, own=0.4, cores=4); line(row="logic_10k", way="d4", turn=1, run=run, seconds=None, failed="by hand")
        line(row="logic_10k", verdict=word)
    line(row="pll", way="t1", turn=0, run=3, seconds=1.0, own=None, cores=1); line(row="pll", verdict="exit 1 a fault")
    said = io.StringIO()
    with contextlib.redirect_stdout(said): final.table()
    assert "on one core, n1: 5.0 times" in said.getvalue() and "9.000" not in said.getvalue() and "VOID: exit 1" in said.getvalue(), said.getvalue()
    # One stopped or failed on its second turn keeps the time of its first, and the line says what became of it.
    assert "8.000 s (8.000 to 8.000), 1 turns, 3.0 cores at work, 0.000 s of processors, its own clock 7.500; then stopped at 13.0 s" in said.getvalue() and "0.500 s (0.500 to 0.500), 1 turns" in said.getvalue() and "FAILED: by hand" in said.getvalue(), said.getvalue()
# Four cores are never held against ngspice's one: n4 took 16 s in three turns and others disturbed each, n1 took 36 alone, ours 0.7 (the row asap7_4000_right of 28 December, by hand). Nor against n8's 19 s while n4 was faster, until a turn of n4 counts.
with tempfile.TemporaryDirectory() as d:
    final.KEPT, final.OUT = d + "/k", d
    def said_of(*more):
        open(final.KEPT, "w").write("")
        for way, t, others in (("t1", 2.4, 0), ("t4", 0.7, 0), ("typed", 0.7, 0), ("n1", 36.0, 0), ("n4", 16.0, 0.19), ("n4", 17.0, 0.5), ("n4", 18.0, 2.0), *more): line(row="logic_10k", way=way, turn=0, run=1, seconds=t, own=None, cores=1, others=others)
        said = io.StringIO()
        with contextlib.redirect_stdout(said): final.table()
        return said.getvalue()
    said = said_of(); assert said.count("NOT COMPARED, no setting of ngspice on four threads") == 2 and "times" not in said.split("t4: NOT")[1] and "one core, n1: 15.0 times" in said and "3 turns thrown out and none counts, the least disturbed 16.000 s beside 0.19 of a core" in said, said
    said = said_of(("n8", 19.0, 0)); assert "typed: NOT COMPARED, n4 ran faster than n8" in said and "t4: NOT COMPARED" in said, said
    said = said_of(("n8", 19.0, 0), ("n4", 15.4, 0.05)); assert "t4 against ngspice's fastest on 4 or fewer, n4: 22.0 times" in said and "any count, n4: 22.0 times" in said and "; 3 turns thrown out" in said, said
# One circuit, by hand. Ours swings by a third too little and lies 3% off, ngspice's one setting swings right and lies 10% off: ngspice is wrong and out, and ours is wrong as well, so lost, and not merely in no median (`buck_converter`, 28 December). With ours right it is in no median.
swings_ = lambda rms, swing: {"error": [rms, rms], "swing": swing}
def said_by(mine, theirs, bad): return final.outcome({"t1": [{"seconds": 1.0, "judged": mine}], "s1": [{"seconds": 2.0, "judged": theirs} | ({"wrong": True} if bad else {})]}, "t1", 1)
assert said_by(swings_(0.03, 0.36), swings_(0.1, 0.08), True) == (0, "ours wrong") and said_by(swings_(0.001, 0), swings_(0.1, 0.08), True) == (None, "no setting of ngspice right, in no median") and said_by(swings_(0.001, 0), swings_(0.001, 0), False) == (2.0, "")
# A program that still runs is not written over but replaced: its file is busy, and the turn after must not end for it.
with tempfile.TemporaryDirectory() as d:
    program = os.path.realpath(sys.executable); copy = final.fresh(program, d + "/p"); os.chmod(copy, 0o755); runs = subprocess.Popen([copy, "-I", "-c", "input()"], stdin=subprocess.PIPE, stderr=subprocess.DEVNULL, env=os.environ | {"PYTHONHOME": sys.base_prefix})
    try: assert runs.poll() is None and final.fresh(program, d + "/p") == copy and os.path.getsize(copy) == os.path.getsize(program)
    finally: runs.kill(); runs.wait()
# The clock holds the process alone. By the kernel: a shell that says what it is given, where it stands and on which cores, and its exit code; one that sleeps 0.2 s takes that, and is stopped at 0.05.
# Beside the start that final.py had, `taskset` through Python's subprocess, one that does nothing takes at least 0.3 ms less, by the least of 40 turns of each.
with tempfile.TemporaryDirectory() as d:
    d = os.path.realpath(d); sh = os.path.realpath(shutil.which("sh")); nothing, sleep = [shutil.which("true")], [shutil.which("sleep"), "0.2"]; free = os.sched_getaffinity(0)
    work = {c: final.busy(str(c)) for c in free if c < os.cpu_count() // 2}; time.sleep(0.3); core = str(min(work, key=lambda c: final.busy(str(c)) - work[c]))  # where others do least
    took, code, said = final.bare([sh, "-c", "echo $0 $PWD; echo wrong >&2; while read -r a b; do case $a in Cpus_allowed_list:) echo $b;; esac; done < /proc/self/status; exit 3", "word"], core, d); assert code == 3 and said.split() == ["word", d, "wrong", core], said
    assert 0.2 <= final.bare(sleep, core, d)[0] < 0.4 and final.bare(sleep, core, d, 0.05)[1] is None and os.sched_getaffinity(0) == free and os.getcwd() != d
    def old():
        began = time.perf_counter(); subprocess.run([shutil.which("taskset"), "-c", core, *nothing], capture_output=True, text=True, cwd=d, env={"HOME": d, "PATH": "/usr/bin", "PWD": d}); return time.perf_counter() - began
    turns = [(final.bare(nothing, core, d)[0], old()) for _ in range(40)]; least = [min(t) for t in zip(*turns)]; assert least[0] + 3e-4 < least[1], least
print("lengths refused, a second run counts alone, a fault is void, four cores are held against four, a wrong answer is lost beside another")
# The race. n1 takes 10 s, n1b 10.5 and stays, n4 12 (over 1.15 times n1: out after two turns), n4b 14 (stopped at 13), n8 9 but wrong, s1 fails; t4 fails on the second turn.
with tempfile.TemporaryDirectory() as d:
    final.OUT, final.KEPT = d, d + "/k"; open(d + "/x.cir", "w").write("t\n.control\nop\nwrdata x.data v(x)\n.endc\n.end\n"); calls = []
    takes = {"typed": 1.0, "t1": 3.0, "t4": 1.5, "n1": 10.0, "n1b": 10.5, "n4": 12.0, "n4b": 14.0, "n8": 9.0}
    def once(row, way, folder, deck=None, limit=None):
        calls.append(way)
        if way == "s1" or way == "t4" and calls.count("t4") == 2: sys.exit("stopped by hand")
        if limit and takes[way] > limit: return {"seconds": limit, "own": None, "cores": 0, "over": True}, None
        answer = folder + "/" + way; write(answer, ["v(x)"], [(1.1 if way == "n8" else 1.0,)]); return {"seconds": takes[way], "own": None, "cores": 1, "points": 1}, answer
    final.once, final.coverage.truth_of = once, lambda name, word, rows=(): [[0, 1.0]]
    final.keep = lambda row, way, turn, found: open(final.KEPT, "a").write(json.dumps({"row": row, "way": way, "turn": turn, "run": 1} | found) + "\n")
    final.race("some.op", ("typed", "t1", "t4"), ["n1", "n1b", "n4", "n4b", "n8", "s1"], 4, d + "/x.cir")
    assert {w: calls.count(w) for w in dict.fromkeys(calls)} == {"typed": 4, "t1": 4, "t4": 2, "n1": 4, "n1b": 4, "n4": 2, "n4b": 1, "n8": 1, "s1": 1}, calls
    # One turn is all a slow circuit gets, but for one that lies within 10% of the fastest: there one turn would decide who won.
    calls.clear(); final.race("slow.op", ("typed",), ["n1"], 1, d + "/x.cir"); assert calls == ["typed", "n1"]
    calls.clear(); takes["typed"] = 9.5; final.race("near.op", ("typed",), ["n1"], 1, d + "/x.cir"); assert calls == ["typed", "n1", "n1", "typed"]; takes["typed"] = 1.0
    os.remove(final.KEPT); calls.clear(); final.race("some.op", ("typed", "t1", "t4"), ["n1", "n1b", "n4", "n4b", "n8", "s1"], 4, d + "/x.cir")
    # Others at work: every second run of ours has half a core of theirs beside it, and is run again until three are quiet; the table knows the quiet ones alone. One that is never quiet ends after four times the turns, without a time.
    calls.clear(); loud = {"typed": lambda n: n % 2, "t1": lambda n: 1}; plain = final.once
    def beside(row, way, *more):
        found, answer = plain(row, way, *more); return found | {"others": 0.5 * loud[way](calls.count(way)) if way in loud else 0.0, "seconds": found["seconds"] * (1 + loud[way](calls.count(way)) if way in loud else 1)}, answer
    final.once = beside; final.race("loud.op", ("typed", "t1"), ["n1"], 3, d + "/x.cir"); final.once = plain
    assert {w: calls.count(w) for w in dict.fromkeys(calls)} == {"typed": 6, "t1": 13, "n1": 3}, calls
    kept_ = {}
    for l in open(final.KEPT):
        r = json.loads(l)
        if r["row"] == "all loud.op": kept_.setdefault(r["way"], []).append(r)
    middle, _ = final.measured(kept_); assert middle == {"typed": 1.0, "n1": 10.0}, middle
    os.remove(final.KEPT); calls.clear(); final.race("some.op", ("typed", "t1", "t4"), ["n1", "n1b", "n4", "n4b", "n8", "s1"], 4, d + "/x.cir")
    # The table. Beside some.op: wrong.op, where our answer is wrong, lost though it is ten times as fast; stuck.op, which ngspice fails here; a.op, which we do not end, b.op, which ngspice does not, c.op, which nobody does, and held.op, whose deck is elsewhere.
    whole, stops = {"ngspice": {"KLU": {"whole": True, "seconds": 1.0}}, "core": {}, "transistors": 0}, {"ngspice": {}, "core": {}, "transistors": 0}
    final.records = lambda: {"some.op": whole, "wrong.op": whole, "stuck.op": whole, "a.op": whole, "b.op": stops, "c.op": stops, "held.op": whole}
    final.deck_path = lambda name: None if name == "held.op" else d + "/x.cir"
    json.dump({n: ["no" if n in ("a.op", "c.op") else "whole", 1.0] for n in ("some.op", "wrong.op", "stuck.op", "a.op", "b.op", "c.op")}, open(d + "/typed.json", "w")); json.dump({"b.op": {"n1": "no", "s1": "no"}}, open(d + "/asked.json", "w"))
    assert set(final.circuits()) == {"some.op", "wrong.op", "stuck.op"}
    good, off = {"error": [0, 0], "swing": None}, {"error": [0.1, 0.1], "swing": None}
    for way, seconds, judge in (("typed", 1.0, off), ("t1", 1.0, off), ("n1", 10.0, good)): final.keep("all wrong.op", way, 0, {"seconds": seconds, "judged": judge})
    for way in ("typed", "t1", "t4"): final.keep("all stuck.op", way, 0, {"seconds": 1.0, "judged": good})
    final.keep("all stuck.op", "n1", 0, {"seconds": None, "failed": "by hand"})
    said = io.StringIO()
    with contextlib.redirect_stdout(said): final.table()
    said = said.getvalue(); line = {w: next(l for l in said.split("\n") if f", {w} against" in l) for w in ("t1", "t4", "typed")}
    assert "7 rows, 3 run; 1 not ended by ours, lost: a.op; 1 not ended by ngspice, in no median: b.op; 1 ended by neither: c.op; 1 held out, with their decks elsewhere: held.op" in said, said
    # One core: 10/3, a wrong one and a.op, so 3.33, 0 and 0: the median is 0, and draws of three have medians of 0 or 3.33. stuck.op is told and in none. n8's 9 s are wrong and no rival, so any count is held against n1: 10, 0, 0.
    assert "median 0.00 of 3 circuits (0.00 to 3.33" in line["t1"] and "lost 2" in line["t1"] and "ours wrong 1: wrong.op" in line["t1"] and "a setting of ngspice wrong and left out 1: some.op" in line["t1"] and "in no median 1: stuck.op" in line["t1"], line["t1"]
    assert "(0.00 to 10.00" in line["typed"] and "ours failed here 1: wrong.op" in line["t4"], line
    # What the race before the window found far behind stays out, with its threads: over 1.5 times the least instructions, or no end.
    json.dump({"logic_10k": {"n1": 100.0, "n1b": 149.0, "s1": 151.0}, "pll": {"n1": 100.0, "n1b": "no end", "s1": 90.0}}, open(d + "/race.json", "w"))
    assert final.ways_of("logic_10k")[1] == ("n1", "n1b", "n4", "n4b", "n8") and final.ways_of("pll")[1] == ("n1", "n4", "n8", "s1", "s4")
print("the race drops what is behind, wrong or stopped, and nobody leaves the table without a word")
import before
with tempfile.TemporaryDirectory() as d:
    # The careful runs: the first level's lie 1e-2 V apart at a point at rest, the second's 4e-4 V; ngspice's half of the first is there already, as an older script left it.
    before.OUT = final.OUT = d; os.makedirs(d + "/careful"); json.dump({"rows": [[0, 1.0]], "options": before.LEVELS[0][0], "seconds": 5.0}, open(d + "/careful/grid_1m.json", "w")); asked = []
    final.rows_of, final.deck_of, final.asked_of = lambda path, answer: [[0, answer]], lambda path, options="": options, lambda path: "op"
    before.tried = lambda row, way, path, text, limit=0: (asked.append((way, text.split()[-5 if "chgtol" in text else 0])), (1.0, 1.01 if len(asked) == 1 else 1.0004 if way == "t4" else 1.0))[1]
    with contextlib.redirect_stdout(io.StringIO()): before.careful("grid_1m")
    assert [w for w, _ in asked] == ["t4", "n1", "t4"] and "reltol=1e-6" in asked[1][1] and "reltol=1e-6" in asked[0][1] and "reltol=1e-7" in asked[2][1], asked  # ours always finer than ngspice's half
    own = final.kept("careful/grid_1m"); assert abs(own["agree"] - 4e-4) < 1e-9 and own["part"] == 40 and own["rows"] == [[0, 1.0]], own
    write(d + "/r", ["time", "v(x)", "v(y)"], [(0, 1, 2), (1, 9, 9), (2, 3, 4)]); assert before.ends(d + "/r") == [{"time": 0, "v(x)": 1, "v(y)": 2}, {"time": 2, "v(x)": 3, "v(y)": 4}]
print("two careful runs are made finer until they agree; the first and last points of a file")
with tempfile.TemporaryDirectory() as d:
    # The cheapest right setting: a delay is off by 7.8% at reltol=1e-3, by half of that a step half as long, and by a tenth of the tolerance's part of it; the work grows with the steps, and a tighter tolerance costs a tenth more each time.
    before.OUT = final.OUT = d; os.makedirs(d + "/careful"); json.dump({"rows": [[0, 1, 0], [2, 0, 0], [4, 0, 1]], "agree": 0}, open(d + "/careful/asap7_1000.json", "w"))
    final.finer = lambda path, way, options, part: (options, part); asked = []
    def counted(way, path, row, text, limit):
        options, part = text; tight = {"1e-3": 0, "3e-4": 1, "1e-4": 2, "3e-5": 3, "1e-5": 4}[options.split()[0][7:]]; off = 0.078 / 2 ** (part - 1) / (1 if "trtol" not in options else 4) / 2 ** tight
        asked.append((way, options, part)); return part * 1.1 ** tight * (3 if "trtol" in options else 1), 1.0, [[0, 1, 0], [2, 0, 0], [2 + 0.0, 0, 0], [4 + 4 * off, 0, 1]]
    before.counted = counted
    with contextlib.redirect_stdout(io.StringIO()): before.settings(["asap7_1000"])
    best = final.kept("settings")["asap7_1000"]
    # y crosses at 3 s + 2 off, and x at 1: off by `off` itself. In work: 1e-3 wants part 4 (7.8% to 0.98%), work 4; 3e-4 part 3, 3.3; 1e-4 part 2, 2.42; 3e-5 part 1, 1.331; 1e-5 costs more; with trtol=1 all do.
    assert best["ours"]["options"] == "reltol=3e-5" and best["ours"]["part"] == 1 and abs(best["ours"]["instructions"] - 1.331) < 1e-9 and best["ngspice"] == best["ours"], best
print("a delay by hand, and the cheapest setting that holds it")
