"""The final measurement: every headline as a user types it, beside ngspice at its fastest right setting. One table of rows; everything else follows from it.

    python3 final.py list [row]...      every call as it would be typed; starts nothing
    python3 final.py time [row]...      how long each row takes, by the old records; starts nothing
    python3 final.py files              what is missing of programs and decks; starts nothing
    python3 final.py run <row> [turns]  one row, by final.sh; a line a run into final.jsonl
    python3 final.py read [row]...      `circuit-spice check` over the decks: whether each is read, and how large it is; `read all` over the table's 152
    python3 final.py verdict <row> <how the run ended: exit 0>
    python3 final.py table              what final.jsonl holds, a row a headline
`before.py` makes, beside other work and without a clock, what this file goes by: the careful runs, who ends which circuit today, which settings are worth a race.
Beside the headlines: `run all <k> <of>` one piece of the coverage table's 174 rows, by the command and by whichever of ngspice's settings the old table had
fastest; `run layout_rw_night` ngspice's whole run of the layout, once.

Ours: `circuit-spice deck.cir out=o.raw format=raw`, with an empty data folder, so that no calibration is found: `typed`, on the four cores or the eight that a free machine would give the deck (`few`); `t1` and `t4` with threads=1 on one core and
threads=4 on the four of one cache. `check` reads the deck and builds it once: what a user's number holds before the run. `d1` and `d4`: the engine's own number, `vs-driver`'s build and run, nothing read or written.
A machine in use: nothing of anybody is halted. final.sh keeps our own builds off cores 0 to 7, as timed.sh does; beside every run stands what others did on its cores and their second threads, and one with over a tenth of a core of it (0.3 where it takes over
30 s) is run again and counts in no median. `c1` and `c4` are `t1` and `t4` once more in the same turns: where they lie over a hundredth from them the row says NOT DECIDED. The processors' seconds stand beside the wall's.
ngspice 47: the same deck but for its `.options`, `ngspice -b -r n.raw deck.cir`; KLU, with `bypass=1` and without, one core (serial build) and four (OpenMP, 4 threads).
Every setting that `before.py race` did not find far behind runs twice: KLU, KLU with `bypass=1` and Sparse on one core and on four threads, KLU on eight. Then those stay that came within 15% of the fastest on as many cores or fewer. One that takes 1.3 times
as long as the fastest so far is stopped there and is out.
The judge is neither side as typed. For the headlines it is a careful run by both programs, which have to agree within a tenth of what counts as wrong, or the row is not compared (`before.py careful`); for the circuits of the table ngspice's careful
run alone (research/coverage/fine), which is the harder judge for us. It goes by the coverage table's own rule (`coverage.wrong`, `coverage.moves`): wrong is over 0.5% of a node's own swing, root mean square over
400 even times, and over twice as far as the other side; or a swing off by a tenth where the other's is not. A setting that is wrong is out; where we are, the row says so. An operating point is held in volts, so 5 mV are allowed there.
Times are of the whole process, reading and writing in it, on both sides, and of nothing of ours beside it (`bare`); ngspice's own "Total analysis time" is kept beside. Decks and answers lie in /dev/shm.
No run counts by its clock alone: its exit code is 0, it says what it should, and its answer has the length its card asks for (`whole`).
$FINAL: the program (work/bin/final: bin/circuit-spice, bin/vs-driver, commit), built with
`-Dmodels=all`: the default build has no bipolar, no MOS2 or MOS3, no JFET and no FinFET, which a third of the table and two headlines want; `read` and `read all` say whether it does. $FINAL_OUT: the numbers and the decks nobody keeps (work/final).
"""
import glob
import hashlib
import json
import os
import random
import re
import shutil
import signal
import statistics
import struct
import subprocess
import sys
import tempfile
import time

sys.path.append(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../coverage"))
import run as coverage  # noqa: E402

P = "/home/omare/Documents/Projects/Ongoing/spice-work"
W = P + "/claude/work"
FINAL = os.environ.get("FINAL", W + "/bin/final")          # the program to be measured: bin/circuit-spice, bin/vs-driver, commit
NG, NG_OMP = P + "/rivals/ng47/bin/ngspice", P + "/rivals/ng47-omp/bin/ngspice"
OUT = os.environ.get("FINAL_OUT", W + "/final")
KEPT = os.path.join(OUT, "final.jsonl")
C, A, D = P + "/coverage/decks/", P + "/rivals/try/awake/", W + "/decks/"
F = os.path.join(OUT, "decks/")  # decks.py writes them: the FinFETs, and digital_pll from its settled state
RUN = round(time.time())  # which process wrote a line: a row that runs again counts by its last
WRONG = 5e-3  # `coverage.wrong`
DELAY = 0.01  # of the delay, by which a side may miss it before its row wants a setting of its own
AGREE = WRONG / 10  # as far as the two careful runs of a headline may lie apart
SLOWER, BEHIND = 1.15, 1.3  # a setting stays within the first of the fastest, and is stopped at the second
FAR = 1.5  # times the least instructions: instructions are no seconds, so more than `SLOWER`
LONGEST = 900  # seconds for a circuit that may have no end

# ngspice's seconds: None where nobody raced it or it never ended, False where the setting has no meaning (no device to pass by)
# name: (headline, ngspice's deck, the driver's, turns, old seconds of ngspice: [1 core, bypass; 4 threads, bypass], old seconds of ours: t1, t4, note)
ROWS = {
    "logic_10k": ("logic_10k, 0.36 ns", A + "logic_10k.cir", A + "logic_10k.txt", 5, (16.2, 17.0, 14.7, 14.5), (0.364, 0.164), ""),
    "drawn_10k": ("SkyWater as drawn, 0.36 ns", A + "drawn_10k.cir", A + "drawn_10k.txt", 5, (31.1, 27.9, 27.0, 24.7), (1.60, 0.633), ""),
    "drawn_10k_2ns": ("SkyWater as drawn, to 2 ns", A + "drawn_10k_2ns.cir", A + "drawn_10k_2ns.txt", 3, (90.9, None, 85.7, None), (7.22, 3.31), "bypass=1 never raced"),
    "logic_10k_awake": ("logic_10k_awake", A + "logic_10k_awake.cir", A + "logic_10k_awake.txt", 9, (4.63, 4.31, 2.69, 2.65), (0.614, 0.185), ""),
    "asap7_4000": ("4,000 FinFETs", F + "asap7_2000.cir", F + "asap7_2000.txt", 5, (30.0, None, 15.0, None), (1.67, 0.47), "bypass=1 never raced"),
    "asap7_1000": ("1,000 FinFETs", F + "asap7_500.cir", F + "asap7_500.txt", 9, (5.4, None, 1.9, None), (0.42, 0.126), "bypass=1 never raced"),
    "pll_settled": ("digital_pll from a settled state", F + "digital_pll.cir", F + "digital_pll.txt", 9, (6.0, None, 5.0, None), (0.49, 0.21), "bypass=1 never raced; ngspice's seconds are of release 45.2, on 4 threads a guess"),
    "pll": ("digital_pll from its operating point", C + "digital_pll.tran.cir", C + "digital_pll.tran.txt", 5, (15.2, None, 12.0, None), (3.44, 1.73), "in no headline: 4.4 and 7.0 times in the coverage table"),
    "grid_1m": ("a grid of a million nodes at rest", C + "grid_1m.op.cir", C + "grid_1m.op.txt", 3, (64.1, False, None, None), (9.51, 6.73), "ngspice's four threads did not end in 76 s; reading 102 MB is in no record"),
    "ibmpg6": ("IBM's ibmpg6 at rest", C + "power_grid_ibm.op.cir", C + "power_grid_ibm.op.txt", 3, (72.1, False, None, None), (6.61, 8.01), "ngspice's four threads did not end in 84 s; its reading is in no record"),
    "layout_rw": ("layout_rw, 19.4 ns", D + "layout_rw.cir", D + "layout_rw.txt", 2, (13_000, None, None, None), (360, 148), "ours on one thread by layout_100k's ratio, 2.4"),
    "layout_rw_night": ("layout_rw by ngspice, whole", D + "layout_rw.cir", D + "layout_rw.txt", 1, (7_795, None, None, None), (360, 148), "2 h 10 min, the whole run of 27 December, `night/n1.json`"),
}
RIGHT = "_right"  # the same deck, each side at the cheapest setting that keeps its delay within `DELAY` of the careful run's (`before.py settings`)
ROWS |= {row + RIGHT: (ROWS[row][0] + ", each side at its cheapest setting with the right delay", *ROWS[row][1:]) for row in ("asap7_4000", "asap7_1000")}
# Held-out circuits of which somebody read something in a log: named in the table, and no judge of anything that was decided.
SEEN = ("opamp_741", "cram", "ram2k", "buck_converter", "line_driver", "pll_with_loop", "power_grid_ibm", "ring")
# No row can hold these: the command has no word for a card. They stay the driver's, and the caption says so.
CARD = ["evaluate=cuda", "window=12"]
SETTINGS = {"n1": (0, " klu acct"), "n1b": (0, " klu acct bypass=1"), "n4": (4, " klu acct"), "n4b": (4, " klu acct bypass=1"), "n8": (8, " klu acct"), "s1": (0, " acct"), "s4": (4, " acct")}  # s: Sparse 1.3
OURS = ("typed", "t1", "t4", "check", "d1", "d4", "c1", "c4")  # c1 and c4: t1 and t4 once more, which say how far two runs of one thing lie apart
DISTURBED, LONG = (0.1, 0.3), 30  # of a core, others' work beside a run, and beside one of over so many seconds


def ways_of(row):
    """Our ways and ngspice's settings for a row: what `list` shows and what `run` runs."""
    if row.endswith("night"):
        return ("typed",), ("n1",)
    if row == "layout_rw":
        return OURS, ()  # its ngspice is a night of its own
    ours = [w for w in OURS if w[0] != "d" or not row.endswith(RIGHT)]  # the driver has no word for a tolerance
    return tuple(ours), tuple(w for w in SETTINGS if family(w) not in behind(row) and not (w[2:] and ROWS[row][4][1] is False))


def family(way):
    """The serial setting that a threaded one is of: they do the same work."""
    return way[0] + "1" + way[2:]


def behind(row):
    """The settings that `before.py race` found over `FAR` times the instructions of the least, or did not see end."""
    took = kept("race").get(row.removesuffix(RIGHT), {})
    least = min((v for v in took.values() if isinstance(v, (int, float))), default=0)
    return {w for w, v in took.items() if not isinstance(v, (int, float)) or v > FAR * least}


def circuits():
    """The rows of the coverage table that both sides end, as rows of this one: name to (deck, turns, ngspice's ways, seconds of one turn)."""
    found, typed, again = {}, kept("typed"), kept("asked")
    for name, record in records().items():
        if not deck_path(name) or enders(name, record) != (True, True):
            continue
        ways = []
        for solver, letter in (("KLU", "n"), ("Sparse", "s")):
            ways += [(v["seconds"], letter + n) for n, v in (("1", record["ngspice"].get(solver)), ("4", record["ngspice"].get(solver + ", 4"))) if v and v.get("whole") and v.get("seconds")]
        ways = ways or [(t, w[0] + n) for w, t in again[name].items() if w in ("n1", "s1") and isinstance(t, (int, float)) for n in "14"]
        best = [min(w for w in ways if w[1][1] == n) for n in "14" if any(w[1][1] == n for w in ways)]
        ours = [v["seconds"] for v in (record["core"].get("1"), record["core"].get("4")) if v and v.get("status") == "complete"] or [typed[name][1]]
        turn = sum(t for t, _ in best) + ours[0] + 2 * ours[-1]
        ways = [w for _, w in best]
        if name.endswith(".tran") and record["transistors"] >= coverage.MANY and "n1b" not in behind(name):
            ways += ["n1b", "n4b"]  # what passes a device by is the faster of the two only there
        found[name] = (deck_path(name), 1 if turn > 30 else 3, ways, turn)
    return found


def kept(name):
    """What `before.py` left in $FINAL_OUT/<name>.json."""
    path = f"{OUT}/{name}.json"
    return json.load(open(path)) if os.path.exists(path) else {}


def deck_path(name):
    """The deck of a circuit of the table: the table's own, or the one `decks.py` wrote in its place. None for a circuit held out, whose deck lies elsewhere."""
    return next((path for path in (F + name + ".cir", C + name + ".cir") if os.path.exists(path)), None)


def records():
    """The coverage table's old records by circuit and analysis."""
    return {os.path.basename(path)[:-5]: json.load(open(path)) for path in sorted(glob.glob(P + "/coverage/results-34/*.json"))}


def enders(name, record):
    """Who ends this circuit whole: ours by today's program (`before.py typed`; the old record where that has not run), ngspice by the record or by `before.py ask`."""
    typed, asked = kept("typed").get(name), kept("asked").get(name, {})
    ours = typed[0] == "whole" if typed else {"1", "4"} <= {k for k, v in record["core"].items() if v.get("status") == "complete"}
    return ours, any(v.get("whole") and v.get("seconds") for v in record["ngspice"].values()) or any(isinstance(asked.get(w), (int, float)) for w in ("n1", "s1"))


def deck_of(path, options=""):
    """The deck as a user types it: the analysis and the nodes of its `.control` block as cards, its `.options` line gone or the one asked for."""
    body, _, block = open(path).read().partition("\n.control")
    body = re.sub(r"(?mi)^\.options .*\n", "", body + "\n")
    asked = [f".{row}" for row in re.findall(r"(?m)^ *((?:op|dc|ac|tran|noise)\b.*)$", block)]
    nodes = re.search(r"(?m)^ *wrdata \S+ (.*)$", block)
    if len(asked) != 1 or not nodes:
        sys.exit(f"{path}: one analysis and one wrdata line are wanted")
    return body.rstrip("\n") + "\n" + (f".options{options}\n" if options else "") + asked[0] + "\n.save " + " ".join(dict.fromkeys(re.sub(r"\bv[ri]\(", "v(", nodes[1]).split())) + "\n.end\n"


def asked_of(path):
    """The analysis that a deck's `.control` block asks for, as it stands there."""
    return re.search(r"(?m)^ *((?:op|dc|ac|tran|noise)\b.*)$", open(path).read().partition("\n.control")[2])[1].strip()


def beside(path):
    """The deck at `path` for our command: ngspice's own, but where that one names a compiled model and `decks.py` wrote ours beside it."""
    ours = path.removesuffix(".cir") + ".ours.cir"
    return ours if os.path.exists(ours) else path


def swings(row):
    """Whether a circuit swings by itself, so that its phase is nobody's fault."""
    return "pll" in row or any(c["name"] == row.rsplit(".", 1)[0] and "drive=autonomous" in c["is"] for c in coverage.CIRCUITS)


def finer(path, way, options, part):
    """The deck of `path` as `way` takes it, at `options` and in steps of at most a `part`th of ngspice's own longest."""
    source, asked = path if way in SETTINGS else beside(path), asked_of(path)
    text = deck_of(source, SETTINGS.get(way, (0, ""))[1] + " " + options)
    if asked.startswith("tran"):
        _, step, end, *more = asked.split()
        text = text.replace(f".{asked}\n", f".tran {step} {end} 0 {min(float(step), float(end) / 50) / part:.6g}{' uic' if 'uic' in more else ''}\n")
    return text


def compiled(path):
    """The models a deck has compiled for ngspice: its `pre_osdi` lines, which go into .spiceinit."""
    return re.findall(r"(?m)^ *pre_osdi (\S+)", open(path).read().partition("\n.control")[2]) if os.path.exists(path) else []


def call(row, way, deck=None):
    """The words of one run, the cores it is held to, and the lines of its .spiceinit."""
    if way in ("typed", "check"):
        return ["circuit-spice", "deck.cir", "out=o.raw", "format=raw"] if way == "typed" else ["circuit-spice", "check", "deck.cir"], "0-3" if few(deck or ROWS[row][1]) else "0-7", ""
    if way[0] in "tc":
        return ["circuit-spice", "deck.cir", "out=o.raw", "format=raw", f"threads={way[1]}"], "0" if way[1] == "1" else "0-3", ""
    if way in ("d1", "d4"):
        return ["vs-driver", ROWS[row][2], "o.txt", f"workers={way[1]}", "repeats=1"], "0" if way == "d1" else "0-3", ""
    threads, _ = SETTINGS[way]
    start = (f"set num_threads={threads}\n" if threads else "") + "".join(f"osdi {path}\n" for path in compiled(deck or ROWS[row][1]))
    return ["ngspice", "-b", "-r", "n.raw", "deck.cir"], f"0-{threads - 1}" if threads else "0", start


def few(path):
    """Whether a free machine would give the deck four cores of one cache and not eight (KR8, KR12): up to 8,000 devices, current sources among them. Held to those cores the command takes as many by itself."""
    return sum(line[:1].lower() in "mqdjzniegfhbst" for line in open(path, errors="replace").read().partition("\n.control")[0].split("\n")[1:]) <= 8_000


def busy(cores):
    """Seconds of work that the kernel has booked on these cores and their second threads."""
    first, _, last = cores.partition("-")
    mine = {f"cpu{c + more}" for c in range(int(first), int(last or first) + 1) for more in (0, os.cpu_count() // 2)}
    return sum(sum(int(w[k]) for k in (1, 2, 3, 6, 7)) for w in (line.split() for line in open("/proc/stat")) if w[0] in mine) / os.sysconf("SC_CLK_TCK")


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


def rows_of(path, answer):
    """An answer as the careful runs are kept: a row a point, its scale first, then what the deck's `wrdata` line names, a complex node by its parts."""
    words = re.search(r"(?m)^ *wrdata \S+ (.*)$", open(path).read())[1].lower().split()
    first = next(iter(answer))
    columns = [[0.0] * len(answer[first]) if first in words else [getattr(v, "real", v) for v in answer[first]]]
    for word in words:
        part = re.match(r"v([ri])(\(.*\))$", word)
        columns.append([getattr(v, {"r": "real", "i": "imag"}[part[1]]) for v in answer["v" + part[2]]] if part else answer[word])
    return [list(row) for row in zip(*columns)]


def judged(row, path, answer):
    """How far an answer is from the careful run: `error` as [most, root mean square] and, of a transient, how far its swing is off. Of a circuit that swings
    by itself the period's error stands for both, for when it started is no fault. None where the row has no careful run, or two that do not agree."""
    kind, rows, own = asked_of(path).split()[0], rows_of(path, answer), kept("careful/" + row.removesuffix(RIGHT))
    if own.get("agree") is not None:
        truth, two = own["rows"] if own["agree"] <= AGREE else [], False
    else:  # the coverage table's: of a circuit that the two programs start from different points it has one from either, and the nearer counts
        name, word = os.path.basename(path)[:-4].rsplit(".", 1) if path.startswith(C) else (row, "")
        truth, two = coverage.truth_of(name, word, rows), os.path.exists(f"{coverage.ROOT}/fine/{name}.{word}.other.json")
    if not truth:
        return None
    error = coverage.apart(kind, rows, truth)
    swing, period = coverage.moves(rows, truth) if kind == "tran" else (None, None)
    return {"error": [period] * 2 if swings(row) and period is not None else error, "swing": swing, "delay": late(rows, truth) if kind == "tran" and error else None, "two points": two}


def crossings(rows, middles):
    """When each saved node first crosses its middle; None for one that does not."""
    first = []
    for k, middle in enumerate(middles, 1):
        found = next((i for i in range(1, len(rows)) if (rows[i - 1][k] - middle) * (rows[i][k] - middle) <= 0 and rows[i - 1][k] != rows[i][k]), None) if middle is not None else None
        first.append(None if found is None else rows[found - 1][0] + (middle - rows[found - 1][k]) / (rows[found][k] - rows[found - 1][k]) * (rows[found][0] - rows[found - 1][0]))
    return first


def late(rows, truth):
    """By how much of itself one delay is off, and that delay in seconds: from the first saved node that crosses the middle of its swing to the last one that does so for the first time, both as the careful run has them.
    None where fewer than two nodes swing by a tenth of the widest."""
    columns = list(zip(*truth))[1:]
    swing = [max(c) - min(c) for c in columns]
    fine = crossings(truth, [(max(c) + min(c)) / 2 if s > 0.1 * max(swing) else None for c, s in zip(columns, swing)])
    order = sorted((t, k) for k, t in enumerate(fine) if t is not None)
    if len(order) < 2 or not order[-1][0] > order[0][0]:
        return None
    (start, a), (end, z) = order[0], order[-1]
    mine = crossings(rows, [(max(columns[k]) + min(columns[k])) / 2 if k in (a, z) else None for k in range(len(columns))])
    return None if mine[a] is None or mine[z] is None else [(mine[z] - mine[a]) / (end - start) - 1, end - start]


def wrong(one, other):
    """The coverage table's rule for `one` beside `other`, both by `judged`: an answer that cannot be laid over the careful run is wrong too."""
    if not one:
        return False
    still = lambda j: bool(j and j["swing"] and j["swing"] > 0.1)
    return one["error"] is None or still(one) and not still(other) or coverage.wrong(one["error"], other and other["error"])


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


def fresh(program, path):
    """A copy of `program` in a new file at `path`. The old one goes first: the kernel may still hold it as running when its process has just ended, and refuses to have it written over; that ended piece 3 of `all` on 28 December."""
    if os.path.lexists(path):
        os.remove(path)
    return shutil.copy(program, path)


def bare(words, cores, here, limit=None):
    """A process in the folder `here` from its start to its end, and nothing else on the clock: held to `cores` before it begins, what it says in a file. `taskset` and the pipes of Python's subprocess took 0.5 to 1.3 ms more,
    on either side: up to a third of our smallest run. Its seconds, its exit code, None where it was stopped at `limit` seconds, and what it said."""
    free, back, (first, _, last) = os.sched_getaffinity(0), os.getcwd(), cores.partition("-")
    with open(here + "/said", "w+", errors="replace") as said:
        os.chdir(here)
        os.sched_setaffinity(0, range(int(first), int(last or first) + 1))
        began = time.perf_counter()
        child = os.posix_spawn(words[0], words, {"HOME": here + "/data", "XDG_DATA_HOME": here + "/data", "PATH": "/usr/bin", "PWD": here}, file_actions=[(os.POSIX_SPAWN_DUP2, said.fileno(), out) for out in (1, 2)])
        os.sched_setaffinity(0, free)
        os.chdir(back)
        signal.signal(signal.SIGALRM, lambda *_: os.kill(child, signal.SIGKILL))  # a thread that waits instead would start beside the process, 0.1 ms
        signal.setitimer(signal.ITIMER_REAL, limit or 0)
        _, status = os.waitpid(child, 0)
        took = time.perf_counter() - began
        signal.setitimer(signal.ITIMER_REAL, 0)
        said.seek(0)
        return took, None if limit and took >= limit else os.waitstatus_to_exitcode(status), said.read()


def once(row, way, folder, deck=None, limit=None):
    """One run in a folder of its own, by a fresh copy of the program: seconds of the process, its own seconds, cores at work, the answer's file. One stopped at `limit` seconds is `over`."""
    words, cores, start = call(row, way, deck)
    here = os.path.join(folder, way)
    os.makedirs(here + "/data", exist_ok=True)
    if row.endswith(RIGHT) and not os.path.exists(here + "/deck.cir"):
        own = kept("settings")[row.removesuffix(RIGHT)]["ngspice" if way in SETTINGS else "ours"]
        open(here + "/deck.cir", "w").write(finer(ROWS[row][1], way, own["options"], own["part"]))
    if not os.path.exists(here + "/deck.cir") and way[0] != "d":
        open(here + "/deck.cir", "w").write(deck_of((lambda path: path if way in SETTINGS else beside(path))(deck or ROWS[row][1]), SETTINGS[way][1] if way in SETTINGS else ""))
    if start:
        open(here + "/.spiceinit", "w").write(start)
    program = {"circuit-spice": FINAL + "/bin/circuit-spice", "vs-driver": FINAL + "/bin/vs-driver", "ngspice": NG_OMP if SETTINGS.get(way, (0,))[0] else NG}[words[0]]
    os.makedirs(here + "/bin", exist_ok=True)
    copy = fresh(program, os.path.join(here, "bin", words[0]))  # a new file each turn: one keeps its pages, and unlucky ones cost time
    for old in glob.glob(here + "/[on].*"):
        os.remove(old)
    bare([copy, "--version"], cores, here)  # copying 310 MB has emptied the caches; no side's start is to pay for that
    before, work = os.times(), busy(cores)
    took, code, said = bare([copy, *words[1:]], cores, here, limit)
    if code is None:
        return {"seconds": limit, "own": None, "cores": 0, "over": True}, None
    after = os.times()
    spent = after.children_user + after.children_system - before.children_user - before.children_system
    others = max(0.0, busy(cores) - work - spent) / took
    if code:
        sys.exit(f"{row} {way}: exit {code}: {said[-400:]}")
    own = None
    if way in SETTINGS:
        own = float(re.search(r"Total analysis time \(seconds\) = *([\d.eE+-]+)", said)[1])
        if ("Using KLU" in said) != (way[0] == "n"):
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
        if not re.search(r"\d+ nodes?, \d+ elements?", said):
            sys.exit(f"{row} check: it does not say what it read: {said[-200:]}")
    elif way[0] != "d":
        if not answer:
            sys.exit(f"{row} {way}: no answer was written: {said[-300:]}")
        points = whole(f"{row} {way}", open(here + "/deck.cir").read(), raw(answer))
    return {"seconds": took, "bare": True, "own": own, "cores": spent / took, "spent": spent, "others": others} | ({"points": points} if way != "check" and way[0] != "d" else {}), answer


def keep(row, way, turn, found):
    open(KEPT, "a").write(json.dumps({"row": row, "way": way, "turn": turn, "run": RUN, "commit": open(FINAL + "/commit").read().split()[0]} | found) + "\n")


def count_of(way):
    return SETTINGS[way][0] or 1


def fastest(took, way):
    """The least median among the settings on as many cores as `way` or fewer; None where none has run."""
    return min((statistics.median(t) for w, t in took.items() if w in SETTINGS and count_of(w) <= count_of(way)), default=None)


def quiet(run):
    return run.get("others", 0) <= DISTURBED[run["seconds"] > LONG]


def rival(of, middle, most):
    """ngspice's fastest right setting on `most` cores or fewer, by the turns that count, and why nothing of ours may be held against it, or "". A ratio of four cores never falls back on ngspice's one:
    a setting on four threads must have a turn that counts. And none without such a turn may have been faster, for others' work beside a run only makes it slower."""
    ran = [w for w in of if w in SETTINGS and count_of(w) <= most and not of[w][0].get("wrong")]
    right = {w: middle[w] for w in ran if w in middle}
    if not right:
        return None, "no turn of ngspice counts"
    best = min(right, key=right.get)
    faster = [w for w in ran if w not in right and any(r["seconds"] and not r.get("over") and r["seconds"] < right[best] for r in of[w])]
    if all(count_of(w) < min(most, 4) for w in right):
        return best, "no setting of ngspice on four threads has a turn that counts"
    return best, f"{', '.join(faster)} ran faster than {best} and has no turn that counts" if faster else ""


def outcome(of, ours, most):
    """What a circuit says of a way of ours beside ngspice: (its gain, ""), or (0, why it is lost), or (None, why it is in no median).
    Ours is judged first, also where no setting of ngspice is right: there against ngspice as it comes."""
    middle, judges = measured(of)
    best, why = rival(of, middle, most)
    if ours not in middle and (ours not in of or any("failed" in r for r in of[ours])):
        return 0, "ours failed here"
    theirs = judges.get(best) if best else next((judges[w] for w in of if w in SETTINGS and judges.get(w)), None)
    if wrong(judges.get(ours), theirs):
        return 0, "ours wrong"
    if not best and any(of[w][0].get("wrong") for w in of if w in SETTINGS):
        return None, "no setting of ngspice right, in no median"
    if not best and not any(thrown(of[w]) for w in of if w in SETTINGS):
        return None, "ngspice failed here, in no median"
    if why or ours not in middle:
        return None, "not compared, for too few turns count, in no median"
    return middle[best] / middle[ours], ""


def thrown(lines):
    """The turns of a way that others disturbed, in words; the least disturbed one's time where none counts."""
    loud = [r for r in lines if r["seconds"] and not r.get("over") and not quiet(r)]
    least = min(loud, key=lambda r: r["others"], default=None)
    return (f"{len(loud)} turns thrown out" + (f" and none counts, the least disturbed {least['seconds']:.3f} s beside {least['others']:.2f} of a core" if len(loud) == sum("others" in r for r in lines) else "")) if loud else ""


def race(row, ours, settings, turns, deck=None, more={}):
    """Runs `ours` and ngspice's `settings` in turns, on a machine that others use, until each has `turns` quiet runs, or four times as many turns were asked; keeps a line a run, the disturbed ones too.
    A setting has two quiet runs before it can fall out for being slower, and falls out at once where it is stopped, fails or is wrong. One of ours that fails is out too, and the row goes on: the table counts it as lost."""
    path, name = deck or ROWS[row][1], ("all " if deck else "") + row
    with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="final.") as folder:
        took, out, judges, first, bytes_, wanted = {}, set(), {}, None, None, turns
        for turn in range(4 * turns + 1):
            ways = [w for w in (*ours, *settings) if w not in out and len(took.get(w, ())) < (1 if row == "layout_rw" and w[-1] == "1" else wanted)]
            if turns == 1 and turn and not ways and wanted == 1 and any(abs(fastest(took, "n8") / statistics.median(took[w]) - 1) < 0.1 for w in ours if w in took and fastest(took, "n8")):
                wanted, ways = 2, [w for w in (*ours, *settings) if w not in out]  # one turn, unless it would decide who won
            if not ways:
                break
            for way in ways if turn % 2 == 0 else ways[::-1]:
                limit = fastest(took, way) if way in SETTINGS else None
                try:
                    found, answer = once(row, way, folder, deck, limit and max(BEHIND * limit, limit + 1))
                except SystemExit as fault:
                    out.add(way)
                    keep(name, way, turn, more | {"seconds": None, "failed": str(fault)[:300]})
                    continue
                if found.get("over"):
                    out.add(way)
                elif quiet(found):
                    took.setdefault(way, []).append(found["seconds"])
                if way not in judges and answer:
                    values = raw(answer)
                    judges[way] = found["judged"] = judged(row, path, values)
                    if way[0] in "tc":
                        digest = hashlib.sha256(open(answer, "rb").read()).hexdigest()
                        bytes_ = bytes_ or digest
                        found["same bytes"] = digest == bytes_
                        first = first or values
                    elif judges[way] is None and first:  # nobody's careful run: how far the two are apart, and no verdict
                        found["beside ours"] = coverage.apart(asked_of(path).split()[0], rows_of(path, values), rows_of(path, first))
                    elif wrong(judges[way], judges.get("typed")):
                        found["wrong"] = True
                        out.add(way)
                        took.pop(way, None)
                keep(name, way, turn, more | found)
            out |= {w for w in settings if len(took.get(w, ())) == 2 and statistics.median(took[w]) > SLOWER * fastest(took, w)}


def run_circuits(piece, of):
    """One piece of all circuits: the command as typed and on one and four threads, ngspice by the setting the old table had fastest on one core and on four, and past 1,000 transistors with `bypass=1` too."""
    for k, (name, (deck, turns, ways, _)) in enumerate(circuits().items()):
        if k % of == piece:
            race(name, ("typed", "t1", "t4", "c1", "c4"), ways, turns, deck, {"piece": f"piece {piece}"})


def run(row, turns):
    name, _, _, usual, _, _, note = ROWS[row]
    race(row, *ways_of(row), turns or usual)
    print(f"{name}: {turns or usual} turns" + (f"; {note}" if note else ""), flush=True)


def read(rows):
    """Whether our command reads every deck: its own words, no time."""
    for row in rows:
        with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="final.") as folder:
            open(folder + "/deck.cir", "w").write(deck_of(beside(ROWS[row][1])))
            done = subprocess.run([FINAL + "/bin/circuit-spice", "check", "deck.cir"], cwd=folder, capture_output=True, text=True, errors="replace", env={"HOME": folder, "XDG_DATA_HOME": folder, "PATH": "/usr/bin"})
            said = re.search(r"\d+ nodes?, \d+ elements?.*", done.stdout)
            print(f"{row:18} exit {done.returncode}  {said[0] if said else 'NOT READ'}  {(done.stderr or '').strip()[:300]}", flush=True)


def estimate(row):
    """Seconds of one row by the old records at the most: every setting twice, each stopped `BEHIND` the fastest, then the fastest alone. A setting that nobody raced counts as stopped."""
    _, _, _, turns, old, (one, four), note = ROWS[row]
    ours = 3 * one + 4 * four  # t1, c1 and d1; typed, t4, c4 and d4; `check` and the reading are in no record
    if row == "layout_rw":
        return 2 * 4 * four + 3 * one, turns, note
    if row == "layout_rw_night":
        return four + old[0], turns, note
    known = {w: t for w, t in zip(("n1", "n1b", "n4", "n4b"), old) if t}
    race = [min(known.get(w, 1e9), BEHIND * min(t for v, t in known.items() if count_of(v) <= count_of(w))) for w in ways_of(row)[1]]
    return 2 * sum(race) + (turns - 2) * min(known.values()) * 2 + turns * ours, turns, note


def table():
    if not os.path.exists(KEPT):
        sys.exit(f"nothing was measured: no {KEPT}")
    rows = [json.loads(line) for line in open(KEPT)]
    said = {r["row"]: r["verdict"] for r in rows if "verdict" in r}  # the last word on each
    void = {row for row, verdict in said.items() if verdict != "exit 0"}
    last = {}
    for r in rows:
        if "way" in r:
            last[r["row"]] = max(last.get(r["row"], 0), r["run"])
    every = {}
    for r in rows:
        if "way" in r and r["run"] == last[r["row"]] and r.get("piece") not in void:
            every.setdefault(r["row"], {}).setdefault(r["way"], []).append(r)
    for row, (name, *_) in ROWS.items():
        if row not in every:
            continue
        of, (middle, judges) = every[row], measured(every[row])
        ran = {w: [r for r in of[w] if r["seconds"] and not r.get("over") and quiet(r)] for w in middle}
        clock = {w: statistics.median(r["own"] for r in ran[w]) for w in middle if ran[w][0]["own"] is not None}
        faults = [f"{w} FAILED" for w in OURS if w in of and any("failed" in r for r in of[w])] + [f"{w} GIVES OTHER BYTES" for w in of if of[w][0].get("same bytes") is False]
        copies = [f"{w} once more {middle[c] / middle[w]:.3f}" for w, c in (("t1", "c1"), ("t4", "c4")) if {w, c} <= middle.keys()]
        faults += [f"NOT DECIDED, {text}" for text in copies if abs(float(text.split()[-1]) - 1) > 0.01]
        own = kept("careful/" + row.removesuffix(RIGHT))
        faults += ["the two programs start from different points, each held against the careful run from its own"] if (judges.get("typed") or {}).get("two points") else []
        faults += ["OURS IS WRONG"] if wrong(judges.get("typed"), judges.get("n1")) else [] if judges.get("typed") else [f"NOT COMPARED: the two careful runs lie {own.get('agree')} apart" if own else "no careful run: both sides stand beside each other alone"]
        print(f"{name}; the models: {models_of(ROWS[row][1])}{f'  VOID: {said[row][:60]}' if row in void else '' if row in said else '  no verdict: not run by final.sh'}{'  ' + '; '.join(faults) if faults else ''}")
        for w in (*OURS, *SETTINGS):
            if w not in of:
                continue
            what = next((f"stopped at {r['seconds']:.1f} s, {BEHIND} times the fastest" if r.get("over") else f"FAILED: {r['failed'][:90]}" for r in of[w] if r.get("over") or "failed" in r), "")
            if w in middle:
                t = [r["seconds"] for r in ran[w]]
                what = f"{middle[w]:9.3f} s ({min(t):.3f} to {max(t):.3f}), {len(t)} turns, {statistics.median(r['cores'] for r in ran[w]):.1f} cores at work, {statistics.median(r.get('spent', 0) for r in ran[w]):.3f} s of processors" + (f", its own clock {clock[w]:.3f}" if w in clock else "") + (f"; then {what}" if what else "")
            what = "; ".join(x for x in (what, thrown(of[w])) if x)
            if judges.get(w) and judges[w]["error"]:
                what += f"; {judges[w]['error'][1]:.1e} rms from the careful run, {judges[w]['error'][0]:.1e} at the most" + (f", its delay of {1e12 * judges[w]['delay'][1]:.0f} ps off by {100 * judges[w]['delay'][0]:+.2f}%" if judges[w].get("delay") else "") + (", WRONG" if of[w][0].get("wrong") else "")
            elif of[w][0].get("beside ours"):
                what += f"; {of[w][0]['beside ours'][1]:.1e} rms from ours"
            print(f"    {w:6} {what}")
        for w, most in (("t1", 1), ("t4", 4), ("typed", 99)):
            best, why = rival(of, middle, most)
            if w in middle and why and any(v in SETTINGS for v in of):
                print(f"    {w}: NOT COMPARED, {why}")
            elif w in middle and best:
                print(f"    {w} against ngspice's fastest on {'any count' if most == 99 else f'{most} or fewer' if most > 1 else 'one core'}, {best}: {middle[best] / middle[w]:.1f} times"
                      + (f", {statistics.median(r['spent'] for r in ran[best]) / statistics.median(r['spent'] for r in ran[w]):.1f} by the processors' seconds" if "spent" in ran[best][0] and "spent" in ran[w][0] else ""))
        if {"typed", "check", "d4"} <= middle.keys():
            print(f"    a user's number holds: {middle['check']:.3f} s to read and build once, {clock['d4']:.3f} the engine, {middle['typed'] - middle['check'] - clock['d4']:.3f} the rest (the forecast, writing, starting)")
    circuits_table({row[4:]: of for row, of in every.items() if row.startswith("all ")})


def measured(of):
    """Of the lines of a row: per way its median seconds, and what the judge said of it."""
    times = {w: [r["seconds"] for r in lines if r["seconds"] and not r.get("over") and quiet(r)] for w, lines in of.items()}
    return {w: statistics.median(t) for w, t in times.items() if t}, {w: next((r["judged"] for r in lines if r.get("judged")), None) for w, lines in of.items()}


def spread(gains):
    """The middle 95% of the medians of 10,000 draws of as many circuits, with putting back: how far the median hangs on which circuits are asked."""
    draw = random.Random(1)
    medians = sorted(statistics.median(draw.choices(gains, k=len(gains))) for _ in range(10_000))
    return medians[250], medians[-251]


def circuits_table(every):
    """The medians of all circuits, nobody left out without a word: who did not end, who is wrong, who could not be judged. One that we do not end, or get wrong, is lost; one that ngspice does not end
    stands apart and in no headline median."""
    if not every:
        return
    old = records()
    classes = {"not ended by ours, lost": [], "not ended by ngspice, in no median": [], "ended by neither": [], "held out, with their decks elsewhere": []}
    for name, record in old.items():
        if name not in every:
            ours, theirs = enders(name, record)
            kind = "held out, with their decks elsewhere" if not deck_path(name) else "not ended by ours, lost" if theirs and not ours else "not ended by ngspice, in no median" if ours and not theirs else "ended by neither" if not ours else None
            if kind:
                classes[kind].append(name)
    print(f"all circuits: {len(old)} rows, {len(every)} run" + "".join(f"; {len(names)} {what}: {', '.join(names)}" for what, names in classes.items() if names))
    lost = len(classes["not ended by ours, lost"])
    for ours, most in (("t1", 1), ("t4", 4), ("typed", 99)):
        gains, bad = [], {}
        for name, of in every.items():
            middle, judges = measured(of)
            gain, why = outcome(of, ours, most)
            words = [why] if why else []
            words += ["a setting of ngspice wrong and left out"] if any(of[w][0].get("wrong") for w in of if w in SETTINGS) else []
            words += ["not judged"] if not judges.get(ours) and ours in middle else []
            for word in words:
                bad.setdefault(word, []).append(name)
            gains += [] if gain is None else [gain]
        gains += [0] * lost
        low, middle_, high = statistics.quantiles(gains, n=4) if len(gains) > 1 else gains * 3
        print(f"all circuits, {ours} against ngspice's fastest on {'any count' if most == 99 else f'{most} or fewer' if most > 1 else 'one core'}: median {statistics.median(gains):.2f} of {len(gains)} circuits ({spread(gains)[0]:.2f} to {spread(gains)[1]:.2f} by drawing them anew), "
              f"half of them between {low:.2f} and {high:.2f}, lost {sum(g < 1 for g in gains)}" + "".join(f"; {what} {len(names)}: {', '.join(names)}" for what, names in bad.items() if names))
    kinds = {}
    for name in every:
        kinds.setdefault(models_of(deck_path(name)), []).append(name)
    held = {c["name"] for c in coverage.CIRCUITS if c["held out"] == "holdout"}
    print(f"held out, timed and judged and never opened ({sum(name.split('.')[0] in held for name in every)}): {', '.join(name for name in every if name.split('.')[0] in held)}; seen from outside once: {', '.join(SEEN)} (docs/research/16-log.md, 'told:')")
    two = [name for name, of in every.items() if (measured(of)[1].get("typed") or {}).get("two points")]
    if two:
        print(f"the two programs start from different points, each held against the careful run from its own ({len(two)}): {', '.join(two)}")
    print("the models of the circuits run:", "; ".join(f"{kind}: {len(names)}" for kind, names in sorted(kinds.items(), key=lambda k: -len(k[1]))))


# By the type and the level of a `.model` card: what stands on each side. "C and ours": ngspice's own C, and a text of ours written from it (docs/PROVENANCE.md).
MODELS = {"nmos 54": "BSIM4, C and ours", "nmos 1": "MOS1, C and ours", "nmos 2": "MOS2, C and ours", "nmos 3": "MOS3, C and ours", "nmos 56": "BSIM3SOI, C and ours", "npn": "Gummel-Poon, C and ours", "npn 4": "VBIC, C and ours",
          "d": "diode, C and ours", "njf": "JFET, C and ours", "vdmos": "VDMOS, C and ours", "sw": "switch, C and ours", "psp103va": "PSP 103.8.2, one release in both", "bsimcmg_va": "BSIM-CMG 112.1.0, one text in both",
          "bsimcmg": "BSIM-CMG, 107.0.0 in ngspice and 112.1.0 in ours", "asmhemt": "ASM-HEMT, in neither"}


def models_of(path):
    """Which models a deck has, by which text on each side; `none` for a deck of linear elements and sources alone."""
    found = set()
    for kind, more in re.findall(r"(?im)^\.model +\S+ +([a-z_0-9]+)(.*)$", open(path, errors="replace").read()):
        kind, level = {"pmos": "nmos", "pnp": "npn", "pjf": "njf"}.get(kind.lower(), kind.lower()), re.search(r"(?i)\blevel *= *(\d+)", more)
        name = f"{kind} {level[1]}" if level else kind
        found.add(MODELS.get(name, name + ", NOT IN THE LIST"))
    return " + ".join(sorted(found)) or "none"


def main():
    what, rest = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    asked = [r for r in ROWS if not rest or r in rest]
    if what == "list":
        for row in asked:
            print(f"\n{ROWS[row][0]}  [{row}], {ROWS[row][3]} turns" + (f"  ({ROWS[row][6]})" if ROWS[row][6] else "") + f"\n    the deck: {ROWS[row][1]}, its .control block as cards" + (f"; ours: {beside(ROWS[row][1])}, the published cards by .include and M lines, where ngspice has them compiled" if beside(ROWS[row][1]) != ROWS[row][1] else ""))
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
        wanted = [FINAL + "/bin/circuit-spice", FINAL + "/bin/vs-driver", FINAL + "/commit", NG, NG_OMP] + [p for r in ROWS.values() for p in r[1:3]]
        wanted += [f"{OUT}/{name}.json" for name in ("typed", "asked", "race", "settings")] + [f"{OUT}/careful/{row}.json" for row in ROWS if not row.startswith("layout_rw") and not row.endswith(RIGHT)]
        absent = [p for p in wanted if not os.path.exists(p)]
        print("\n".join("MISSING " + p for p in absent) or "all there")
        sys.exit(bool(absent))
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
