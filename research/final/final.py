"""The final measurement: every headline as a user types it, beside ngspice at its fastest right setting. One table of rows; everything else follows from it.

    python3 final.py list [row]...      every call as it would be typed; starts nothing
    python3 final.py time [row]...      how long each row takes, by the old records; starts nothing
    python3 final.py files              what is missing of programs and decks; starts nothing
    python3 final.py run <row> [turns]  one row, under timed.sh all (final.sh); a line a run into final.jsonl
    python3 final.py read [row]...      `circuit-spice check` over the decks: whether each is read, and how large it is; `read all` over the table's 152
    python3 final.py verdict <row> <the last line of timed.sh>
    python3 final.py table              what final.jsonl holds, a row a headline
Beside the headlines: `run all <k> <of>` one piece of the coverage table's 174 rows, by the command and by whichever of ngspice's settings the old table had
fastest; `run layout_rw_night` ngspice's whole run of the layout, once.

Ours: `circuit-spice deck.cir out=o.raw format=raw`, with an empty data folder, so that no calibration is found: `typed`, on all 32 threads of the machine, as
many as it likes; `t1` and `t4` with threads=1 on one core and threads=4 on the four of one cache. `check` reads the deck and builds it once: what a user's number
holds before the forecast. `d1` and `d4`: the engine's own number, `vs-driver`'s build and run, nothing read, written or foretold.
ngspice 47: the same deck but for its `.options`, `ngspice -b -r n.raw deck.cir`; KLU, with `bypass=1` and without, one core (serial build) and four (OpenMP, 4 threads).
The first turn runs every setting; the others the fastest of each number of cores, and what came within 15% of it. A setting whose waveform is not the default's is out.
Times are of the whole process, reading and writing in it, on both sides; ngspice's own "Total analysis time" is kept beside. Decks and answers lie in /dev/shm.
No run counts by its clock alone: its exit code is 0, it says what it should, and its answer has the length its card asks for (`whole`).
$FINAL: the program (work/bin/final: bin/circuit-spice, bin/vs-driver, commit), built with the default models as a user builds it; $FINAL-finfet the same with
`-Dmodels=default,bsimcmg`, for the FinFETs are in no default build. $FINAL_OUT: the numbers and the decks nobody keeps (work/final).
"""
import glob
import hashlib
import json
import os
import re
import shutil
import statistics
import struct
import subprocess
import sys
import tempfile
import time

P = "/home/omare/Documents/Projects/Ongoing/spice-work"
W = P + "/claude/work"
FINAL = os.environ.get("FINAL", W + "/bin/final")          # the program to be measured: bin/circuit-spice, bin/vs-driver, commit
NG, NG_OMP = P + "/rivals/ng47/bin/ngspice", P + "/rivals/ng47-omp/bin/ngspice"
OUT = os.environ.get("FINAL_OUT", W + "/final")
KEPT = os.path.join(OUT, "final.jsonl")
C, A, D = P + "/coverage/decks/", P + "/rivals/try/awake/", W + "/decks/"
F = os.path.join(OUT, "decks/")  # decks.py writes them: the FinFETs, and digital_pll from its settled state
RUN = round(time.time())  # which process wrote a line: a row that runs again counts by its last
WORST = 0.005  # the root mean square over a node's own swing, of the worst node (research/coverage/run.py, `wrong`): over it the two are not one waveform

# ngspice's seconds: None where nobody raced it or it never ended, False where the setting has no meaning (no device to pass by)
# name: (headline, ngspice's deck, the driver's, turns, old seconds of ngspice: [1 core, bypass; 4 threads, bypass], old seconds of ours: t1, t4, note)
ROWS = {
    "logic_10k": ("logic_10k, 0.36 ns", A + "logic_10k.cir", A + "logic_10k.txt", 5, (16.2, 17.0, 14.7, 14.5), (0.364, 0.164), ""),
    "drawn_10k": ("SkyWater as drawn, 0.36 ns", A + "drawn_10k.cir", A + "drawn_10k.txt", 5, (31.1, 27.9, 27.0, 24.7), (1.60, 0.633), ""),
    "drawn_10k_2ns": ("SkyWater as drawn, to 2 ns", A + "drawn_10k_2ns.cir", A + "drawn_10k_2ns.txt", 3, (90.9, None, 85.7, None), (7.22, 3.31), "bypass=1 never raced"),
    "logic_10k_awake": ("logic_10k_awake", A + "logic_10k_awake.cir", A + "logic_10k_awake.txt", 9, (4.63, 4.31, 2.69, 2.65), (0.614, 0.185), ""),
    # Not in a build with the default models: $FINAL wants -Dmodels=all, or bsimcmg named.
    "asap7_4000": ("4,000 FinFETs", F + "asap7_2000.cir", F + "asap7_2000.txt", 5, (30.0, None, 15.0, None), (1.67, 0.47), "bypass=1 never raced"),
    "asap7_1000": ("1,000 FinFETs", F + "asap7_500.cir", F + "asap7_500.txt", 9, (5.4, None, 1.9, None), (0.42, 0.126), "bypass=1 never raced"),
    "pll_settled": ("digital_pll from a settled state", F + "digital_pll.cir", F + "digital_pll.txt", 9, (6.0, None, 5.0, None), (0.49, 0.21), "bypass=1 never raced; ngspice's seconds are of release 45.2, on 4 threads a guess"),
    "pll": ("digital_pll from its operating point", C + "digital_pll.tran.cir", C + "digital_pll.tran.txt", 5, (15.2, None, 12.0, None), (3.44, 1.73), "in no headline: 4.4 and 7.0 times in the coverage table"),
    "grid_1m": ("a grid of a million nodes at rest", C + "grid_1m.op.cir", C + "grid_1m.op.txt", 3, (64.1, False, None, None), (9.51, 6.73), "ngspice's four threads did not end in 76 s; reading 102 MB is in no record"),
    "ibmpg6": ("IBM's ibmpg6 at rest", C + "power_grid_ibm.op.cir", C + "power_grid_ibm.op.txt", 3, (72.1, False, None, None), (6.61, 8.01), "ngspice's four threads did not end in 84 s; its reading is in no record"),
    "layout_rw": ("layout_rw, 19.4 ns", D + "layout_rw.cir", D + "layout_rw.txt", 2, (13_000, None, None, None), (360, 148), "ours on one thread by layout_100k's ratio, 2.4"),
    "layout_rw_night": ("layout_rw by ngspice, whole", D + "layout_rw.cir", D + "layout_rw.txt", 1, (13_000, None, None, None), (360, 148), "3.6 hours, projected; never run whole"),
}
# No row can hold these: the command has no word for a card. They stay the driver's, and the caption says so.
CARD = ["evaluate=cuda", "window=12"]
SETTINGS = {"n1": (0, " klu acct"), "n1b": (0, " klu acct bypass=1"), "n4": (4, " klu acct"), "n4b": (4, " klu acct bypass=1"), "s1": (0, " acct"), "s4": (4, " acct")}  # s: Sparse 1.3
OURS = ("typed", "t1", "t4", "check", "d1", "d4")


def ways_of(row):
    """Our ways and ngspice's settings for a row: what `list` shows and what `run` runs."""
    old = ROWS[row][4]
    if row.endswith("night"):
        return ("typed",), ("n1",)
    if row == "layout_rw":
        return OURS, ()  # its ngspice is a night of its own
    # Four threads that never ended are not asked again.
    return OURS, tuple(w for w in SETTINGS if w[0] == "n" and not (old[2] is None and SETTINGS[w][0]) and not (w[2:] and old[1] is False))


def circuits():
    """The rows of the coverage table as rows of this one: name to (deck, turns, ngspice's ways, seconds of one turn)."""
    found = {}
    for path in sorted(glob.glob(P + "/coverage/results-34/*.json")):
        name, record = os.path.basename(path)[:-5], json.load(open(path))
        took = {k: v["seconds"] for k, v in record["ngspice"].items() if v.get("whole") and v.get("seconds")}
        ours = {k: v["seconds"] for k, v in record["core"].items() if v.get("status") == "complete"}
        ways = []
        for solver, letter in (("KLU", "n"), ("Sparse", "s")):
            ways += [(took[k], letter + ("4" if "4" in k else "1")) for k in (solver, solver + ", 4") if k in took]
        best = [min(w for w in ways if w[1][1] == n) for n in "14" if any(w[1][1] == n for w in ways)]
        if not best or not {"1", "4"} <= ours.keys() or not os.path.exists(C + name + ".cir"):  # a circuit held out has its deck elsewhere
            continue
        turn = sum(t for t, _ in best) + ours["1"] + 2 * ours["4"]
        found[name] = (C + name + ".cir", 1 if turn > 30 else 3, [w for _, w in best], turn)
    return found


def program_of(row, name):
    """Where the program for a row lies."""
    return FINAL + ("-finfet" if row.startswith("asap7") else "") + "/bin/" + name


def deck_of(path, options=""):
    """The deck as a user types it: the analysis and the nodes of its `.control` block as cards, its `.options` line gone or the one asked for."""
    body, _, block = open(path).read().partition("\n.control")
    body = re.sub(r"(?mi)^\.options .*\n", "", body + "\n")
    asked = [f".{row}" for row in re.findall(r"(?m)^ *((?:op|dc|ac|tran|noise)\b.*)$", block)]
    nodes = re.search(r"(?m)^ *wrdata \S+ (.*)$", block)
    if len(asked) != 1 or not nodes:
        sys.exit(f"{path}: one analysis and one wrdata line are wanted")
    return body.rstrip("\n") + "\n" + (f".options{options}\n" if options else "") + asked[0] + "\n.save " + " ".join(dict.fromkeys(re.sub(r"\bv[ri]\(", "v(", nodes[1]).split())) + "\n.end\n"


def ours_of(row):
    """The deck of a row for our command: ngspice's own, but where that one names a compiled model and `decks.py` wrote ours beside it."""
    beside = ROWS[row][1].removesuffix(".cir") + ".ours.cir"
    return beside if os.path.exists(beside) else ROWS[row][1]


def compiled(path):
    """The models a deck has compiled for ngspice: its `pre_osdi` lines, which go into .spiceinit."""
    return re.findall(r"(?m)^ *pre_osdi (\S+)", open(path).read().partition("\n.control")[2]) if os.path.exists(path) else []


def call(row, way, deck=None):
    """The words of one run, the cores it is held to, and the lines of its .spiceinit."""
    if way in ("typed", "check"):
        return ["circuit-spice", "deck.cir", "out=o.raw", "format=raw"] if way == "typed" else ["circuit-spice", "check", "deck.cir"], "0-31", ""
    if way in ("t1", "t4"):
        return ["circuit-spice", "deck.cir", "out=o.raw", "format=raw", f"threads={way[1]}"], "0" if way == "t1" else "0-3", ""
    if way in ("d1", "d4"):
        return ["vs-driver", ROWS[row][2], "o.txt", f"workers={way[1]}", "repeats=1"], "0" if way == "d1" else "0-3", ""
    threads, _ = SETTINGS[way]
    start = (f"set num_threads={threads}\n" if threads else "") + "".join(f"osdi {path}\n" for path in compiled(deck or ROWS[row][1]))
    return ["ngspice", "-b", "-r", "n.raw", "deck.cir"], "0-3" if threads else "0", start


def raw(path):
    """The columns of a binary raw file with one real plot."""
    data = open(path, "rb").read()
    at = data.index(b"Binary:\n")
    head = data[:at].decode()
    points, names = int(re.search(r"No\. Points: *(\d+)", head)[1]), [line.split()[1].lower() for line in head.split("Variables:\n")[1].split("\n") if line.strip()]
    width, parts = len(names), 2 if "complex" in head.lower().split("flags:")[1].split("\n")[0] else 1
    values = struct.unpack(f"<{points * width * parts}d", data[at + 8:at + 8 + 8 * points * width * parts])
    if parts == 2:
        values = tuple(complex(*pair) for pair in zip(values[::2], values[1::2]))
    return {name: values[k::width] for k, name in enumerate(names)}


def apart(a, b):
    """How far two answers are apart: the root mean square over each node's own swing (1 mV at the least), of the worst node, and the worst single distance. A transient
    at every time either has; a sweep row by row, a complex one in both its parts; one point in volts (as research/coverage/run.py, `apart`). None where the two cannot be laid over each other (a noise, whose columns have other names)."""
    names = [n for n in a if n in b and n.startswith("v(")]
    if not names:
        return None
    if "time" not in a or "time" not in b:
        if len(a[names[0]]) != len(b[names[0]]):
            return None
        pairs = [(a[n], b[n]) for n in names]
        if isinstance(a[names[0]][0], complex):
            pairs = [([getattr(v, part) for v in x], [getattr(v, part) for v in y]) for x, y in pairs for part in ("real", "imag")]
        far = [[abs(p - q) / (max(max(x) - min(x), 1e-3) if len(x) > 1 else 1.0) for p, q in zip(x, y)] for x, y in pairs]
        return max((sum(v * v for v in off) / len(off)) ** 0.5 for off in far), max(max(off) for off in far)
    ta, tb = a["time"], b["time"]

    def at(times, values, moments):
        out, k = [], 0
        for t in moments:
            while k + 2 < len(times) and times[k + 1] < t:
                k += 1
            span = times[k + 1] - times[k]
            out.append(values[k] + (values[k + 1] - values[k]) * min(1.0, max(0.0, (t - times[k]) / span)) if span > 0 else values[k + 1])
        return out
    moments = sorted(set(ta) | set(tb))
    square = worst = 0.0
    for n in names:
        swing = max(max(a[n]) - min(a[n]), 1e-3)
        off = [abs(x - y) / swing for x, y in zip(at(ta, a[n], moments), at(tb, b[n], moments))]
        square, worst = max(square, (sum(v * v for v in off) / len(off)) ** 0.5), max(worst, max(off))
    return square, worst


def whole(where, deck, answer):
    """Exits where `answer` has not the length that the deck's card asks for: a transient reaches its end, a point is one, every node saved has its column. Returns the points."""
    asked = re.search(r"(?m)^\.(op|dc|ac|tran|noise)\b *(.*)$", deck)
    saved = {n.lower() for n in re.search(r"(?m)^\.save (.*)$", deck)[1].split()}
    kind, words, points = asked[1], asked[2].split(), len(next(iter(answer.values())))
    lacks = saved - answer.keys() if kind != "noise" else ()
    if kind == "tran":
        end = float(words[1])
        fine = points > 10 and abs(answer["time"][-1] - end) <= 1e-9 * end
    else:
        fine = points == 1 if kind == "op" else points > 1
    if not fine or lacks:
        sys.exit(f"{where}: an answer of {points} points to .{kind} {' '.join(words)[:60]}, which lacks {len(lacks)} of {len(saved)} nodes: not whole")
    return points


def once(row, way, folder, deck=None):
    """One run in a folder of its own, by a fresh copy of the program: seconds of the process, its own seconds, cores at work, the answer's file."""
    words, cores, start = call(row, way, deck)
    here = os.path.join(folder, way)
    os.makedirs(here + "/data", exist_ok=True)
    if not os.path.exists(here + "/deck.cir") and way[0] != "d":
        open(here + "/deck.cir", "w").write(deck_of(deck or (ROWS[row][1] if way in SETTINGS else ours_of(row)), SETTINGS[way][1] if way in SETTINGS else ""))
    if start:
        open(here + "/.spiceinit", "w").write(start)
    program = {"circuit-spice": program_of(row, "circuit-spice"), "vs-driver": program_of(row, "vs-driver"), "ngspice": NG_OMP if SETTINGS.get(way, (0,))[0] else NG}[words[0]]
    os.makedirs(here + "/bin", exist_ok=True)
    copy = shutil.copy(program, os.path.join(here, "bin", words[0]))  # a new file each turn: one keeps its pages, and unlucky ones cost time
    for old in glob.glob(here + "/[on].*"):
        os.remove(old)
    before, began = os.times(), time.perf_counter()
    done = subprocess.run(["taskset", "-c", cores, copy, *words[1:]], cwd=here, capture_output=True, text=True, errors="replace",
                          env={"HOME": here + "/data", "XDG_DATA_HOME": here + "/data", "PATH": "/usr/bin"})
    took, after = time.perf_counter() - began, os.times()
    if done.returncode:
        sys.exit(f"{row} {way}: exit {done.returncode}: {(done.stdout + done.stderr)[-400:]}")
    own = None
    if way in SETTINGS:
        own = float(re.search(r"Total analysis time \(seconds\) = *([\d.eE+-]+)", done.stdout + done.stderr)[1])
        if ("Using KLU" in done.stdout + done.stderr) != (way[0] == "n"):
            sys.exit(f"{row} {way}: ngspice took the other solver")
    if way[0] == "d":
        text = open(here + "/o.txt").read()
        if "status complete" not in text:
            sys.exit(f"{row} {way}: the driver did not end")
        reached = [line.split() for line in text.split("\n") if line.startswith("row ")]
        if not reached or len(reached) < (1 if "\nop" in "\n" + open(ROWS[row][2]).read()[-4000:] else 10):
            sys.exit(f"{row} {way}: the driver gave {len(reached)} rows")
        own = (int(re.search(r"(?m)^build_ns (\d+)", text)[1]) + int(re.search(r"(?m)^run_ns (\d+)", text)[1])) * 1e-9
    answer = next(iter(glob.glob(here + "/[on].raw")), None)
    if way == "check":
        if not re.search(r"\d+ nodes?, \d+ elements?", done.stdout):
            sys.exit(f"{row} check: it does not say what it read: {done.stdout[-200:]}")
    elif way[0] != "d":
        if not answer:
            sys.exit(f"{row} {way}: no answer was written: {(done.stdout + done.stderr)[-300:]}")
        points = whole(f"{row} {way}", open(here + "/deck.cir").read(), raw(answer))
    return {"seconds": took, "own": own, "cores": (after.children_user - before.children_user) / took} | ({"points": points} if way != "check" and way[0] != "d" else {}), answer


def keep(row, way, turn, found):
    open(KEPT, "a").write(json.dumps({"row": row, "way": way, "turn": turn, "run": RUN, "commit": open(FINAL + "/commit").read().split()[0]} | found) + "\n")


def run_circuits(piece, of):
    """One piece of all circuits: the command as typed and on one and four threads, ngspice by the setting the old table had fastest on one core and on four."""
    for k, (name, (deck, turns, ways, _)) in enumerate(circuits().items()):
        if k % of != piece:
            continue
        with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="final.") as folder:
            try:
                for turn in range(turns):
                    order, first = ["typed", "t1", "t4", *ways], None
                    for way in order if turn % 2 == 0 else order[::-1]:
                        found, answer = once(name, way, folder, deck)
                        if turn == 0 and answer:
                            first = first or raw(answer)
                            found["apart"] = apart(first, raw(answer))
                        keep("all " + name, way, turn, found | {"piece": f"piece {piece}"})
            except SystemExit as fault:  # one that fails is a row that failed, and the others go on
                keep("all " + name, "failed", 0, {"piece": f"piece {piece}", "seconds": 0, "said": str(fault)[:300]})


def run(row, turns):
    name, _, _, usual, _, _, note = ROWS[row]
    turns = turns or usual
    ours, settings = ways_of(row)
    with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="final.") as folder:
        first, took, out = None, {}, set()
        for turn in range(turns):
            ways = [*ours, *(w for w in settings if w not in out)]
            for way in ways if turn % 2 == 0 else ways[::-1]:
                if row == "layout_rw" and way in ("t1", "d1") and turn:
                    continue
                found, answer = once(row, way, folder)
                took.setdefault(way, []).append(found["seconds"])
                if turn == 0 and answer:
                    if way == "typed":
                        first, bytes_ = raw(answer), hashlib.sha256(open(answer, "rb").read()).hexdigest()
                    elif way[0] == "t":
                        found["same bytes"] = hashlib.sha256(open(answer, "rb").read()).hexdigest() == bytes_
                    else:
                        found["apart"] = apart(first, raw(answer))
                        if found["apart"] is None or found["apart"][0] > WORST:
                            print(f"{row} {way}: {found['apart']} of the swing apart, root mean square and worst: NOT ONE WAVEFORM, look before the row is quoted", flush=True)
                            out.add(way)
                keep(row, way, turn, found)
            if turn == 0:
                for cores in (0, 4):
                    race = {w: took[w][0] for w in settings if SETTINGS[w][0] == cores and w in took and w not in out}
                    out |= {w for w, t in race.items() if t > 1.15 * min(race.values())}
    print(f"{name}: {turns} turns" + (f"; {note}" if note else ""), flush=True)


def read(rows):
    """Whether our command reads every deck: its own words, no time."""
    for row in rows:
        with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="final.") as folder:
            open(folder + "/deck.cir", "w").write(deck_of(ours_of(row)))
            done = subprocess.run([program_of(row, "circuit-spice"), "check", "deck.cir"], cwd=folder, capture_output=True, text=True, errors="replace", env={"HOME": folder, "XDG_DATA_HOME": folder, "PATH": "/usr/bin"})
            said = re.search(r"\d+ nodes?, \d+ elements?.*", done.stdout)
            print(f"{row:18} exit {done.returncode}  {said[0] if said else 'NOT READ'}  {(done.stderr or '').strip()[:300]}", flush=True)


def estimate(row):
    """Seconds of one row by the old records, and what in it no record holds."""
    _, _, _, turns, old, (one, four), note = ROWS[row]
    ours = 2 * one + 3 * four  # t1 and d1; typed, t4 and d4; `check` and the reading are in no record
    if row == "layout_rw":
        return 2 * 3 * four + 2 * one, turns, note
    if row == "layout_rw_night":
        return four + old[0], turns, note
    pairs = [(old[0], old[1]), (old[2], old[3])]
    all_ = sum(a + (a if b is None else b) for a, b in pairs if a is not None)  # a setting never raced: as long as the other
    best = sum(min(x for x in p if x) for p in pairs if p[0] is not None)
    return all_ + (turns - 1) * best + turns * ours, turns, note


def table():
    if not os.path.exists(KEPT):
        sys.exit(f"nothing was measured: no {KEPT}")
    rows = [json.loads(line) for line in open(KEPT)]
    said = {r["row"]: r["verdict"] for r in rows if "verdict" in r}  # the last word on each
    void = {row for row, verdict in said.items() if not verdict.startswith("exit 0 ALONE")}
    last = {}
    for r in rows:
        if "way" in r:
            last[r["row"]] = max(last.get(r["row"], 0), r["run"])
    rows = [r for r in rows if "way" in r and r["run"] == last[r["row"]] and r.get("piece") not in void]
    for row, (name, *_) in ROWS.items():
        of = {}
        for r in rows:
            if r["row"] == row:
                of.setdefault(r["way"], []).append(r)
        if not of:
            continue
        middle = {w: statistics.median(r["seconds"] for r in of[w]) for w in of}
        own = {w: statistics.median(r["own"] for r in of[w]) for w in of if of[w][0]["own"] is not None}
        bad = [w for w in of if (of[w][0].get("apart") or (0, 0))[0] > WORST] + [w for w in of if of[w][0].get("same bytes") is False]
        print(f"{name}{f'  VOID: {said[row][:60]}' if row in void else '' if row in said else '  no verdict: not under timed.sh'}{'  WAVEFORMS OF ' + ' '.join(bad) if bad else ''}")
        for w in (*OURS, *SETTINGS):
            if w in of:
                t = [r["seconds"] for r in of[w]]
                print(f"    {w:6} {middle[w]:9.3f} s ({min(t):.3f} to {max(t):.3f}), {len(t)} turns, {statistics.median(r['cores'] for r in of[w]):.1f} cores at work" + (f", its own clock {own[w]:.3f}" if w in own else "")
                      + (f"; {of[w][0]['apart'][0]:.1e} rms from ours, {of[w][0]['apart'][1]:.1e} at worst" if of[w][0].get("apart") else ""))
        fastest = {c: min((middle[w] for w in SETTINGS if w in middle and w not in bad and SETTINGS[w][0] == c), default=None) for c in (0, 4)}
        for w, c in (("t1", 0), ("t4", 4), ("typed", 4)):
            if w in middle and fastest[c]:
                print(f"    {w} against ngspice's fastest on {c or 1}: {fastest[c] / middle[w]:.1f} times")
        if {"typed", "check", "d4"} <= middle.keys():
            print(f"    a user's number holds: {middle['check']:.3f} s to read and build once, {own['d4']:.3f} the engine, {middle['typed'] - middle['check'] - own['d4']:.3f} the rest (the forecast, writing, starting)")


    every = {}
    for r in rows:
        if r["row"].startswith("all "):
            every.setdefault(r["row"][4:], {}).setdefault(r["way"], []).append(r)
    failed = [name for name, of in every.items() if "failed" in of]
    if failed:
        print(f"all circuits: {len(failed)} failed and are in no median; what each said is in {KEPT}")
        every = {name: of for name, of in every.items() if name not in failed}
    for ours, n in (("t1", "1"), ("t4", "4"), ("typed", "4")):
        gains, far = [], 0
        for of in every.values():
            theirs = [w for w in of if w in SETTINGS and w[1] == n]
            if ours in of and theirs:
                far += (of[theirs[0]][0].get("apart") or (0, 0))[0] > WORST
                gains.append(statistics.median(r["seconds"] for r in of[theirs[0]]) / statistics.median(r["seconds"] for r in of[ours]))
        if gains:
            print(f"all circuits, {ours} against ngspice on {n}: {len(gains)} rows, median {statistics.median(gains):.2f}, lost {sum(g < 1 for g in gains)}, waveforms apart {far}")


def main():
    what, rest = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    asked = [r for r in ROWS if not rest or r in rest]
    if what == "list":
        for row in asked:
            print(f"\n{ROWS[row][0]}  [{row}], {ROWS[row][3]} turns" + (f"  ({ROWS[row][6]})" if ROWS[row][6] else "") + f"\n    the deck: {ROWS[row][1]}, its .control block as cards" + (f"; ours: {ours_of(row)}, the published cards by .include and M lines, where ngspice has them compiled" if ours_of(row) != ROWS[row][1] else ""))
            for way in sum(ways_of(row), ()):
                words, cores, start = call(row, way)
                line = " ".join(words) + (f"      with .options{SETTINGS[way][1]}" if way in SETTINGS else "") + (f"; .spiceinit: {start.strip()!r}" if start else "")
                print(f"    {way:6} cores {cores:5} {line}")
    elif what == "time":
        total = 0
        for row in asked:
            seconds, turns, note = estimate(row)
            total += seconds
            print(f"{row:18} {turns} turns {seconds / 60:6.1f} min" + (f"   {note}" if note else ""))
        if not rest:
            every = circuits()
            print(f"{'all circuits':18} {len(every)} rows {sum(turns * turn for _, turns, _, turn in every.values()) / 60:6.1f} min   3 turns, 1 where a turn takes over 30 s ({sum(t == 1 for _, t, _, _ in every.values())} rows)")
        print(f"{'the headlines':18}         {(total - (estimate('layout_rw_night')[0] if 'layout_rw_night' in asked else 0)) / 60:6.1f} min, without the night's")
    elif what == "read" and rest == ["all"]:
        held = {line.split("\t")[0] for line in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../coverage/circuits.tsv")) if line.split("\t")[2] == "holdout"}
        bad = []
        for name, (deck, *_) in circuits().items():
            with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="final.") as folder:
                open(folder + "/deck.cir", "w").write(deck_of(deck))
                done = subprocess.run([FINAL + "/bin/circuit-spice", "check", "deck.cir"], cwd=folder, capture_output=True, text=True, errors="replace", env={"HOME": folder, "XDG_DATA_HOME": folder, "PATH": "/usr/bin"})
            if done.returncode:
                bad.append(name)
                print(f"{'one held out' if name.split('.')[0] in held else name:26} exit {done.returncode}  {'' if name.split('.')[0] in held else (done.stdout + done.stderr).strip()[:200]}", flush=True)
        print(f"{len(circuits()) - len(bad)} read, {len(bad)} not")
    elif what == "read":
        read(asked)
    elif what == "files":
        wanted = [FINAL + tail + part for tail in ("", "-finfet") for part in ("/bin/circuit-spice", "/bin/vs-driver", "/commit")] + [NG, NG_OMP] + [p for r in ROWS.values() for p in r[1:3]]
        missing = [p for p in wanted if not os.path.exists(p)]
        print("\n".join("MISSING " + p for p in missing) or "all there")
        sys.exit(bool(missing))
    elif what == "run" and rest[2:] and rest[0] == "all":
        run_circuits(int(rest[1]), int(rest[2]))
    elif what == "run" and rest and rest[0] in ROWS:
        run(rest[0], int(rest[1]) if rest[1:] else 0)
    elif what == "verdict" and rest[1:]:
        open(KEPT, "a").write(json.dumps({"row": rest[0], "verdict": rest[1]}) + "\n")
    elif what == "table":
        table()
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
