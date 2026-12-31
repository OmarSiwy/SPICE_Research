#!/usr/bin/env python3
"""The speed ledger: does a new build still have every optimization of the old one? Old against new over the lines of ledger.tsv, each circuit carrying the rows
of docs/OPTIMIZATIONS.md that its run spends its instructions in.

    busy.sh python3 ledger.py counts <old> <new> [line]...   on a machine at work, in minutes: instructions, counts, memory, answers; exit 1 where one is red
    timed.sh python3 ledger.py clock <old> <new> [line]...   the clock, in turns with a second copy of the old; for what no instruction shows
    baseline.sh <commit> <file>                       builds a commit and records its measures; the file names the commit and may stand for <old> or <new>
    ledger.py record <build>                          the same of a build that is there, on standard output; its folder holds a file `commit`
    ledger.py expect <file> <new> "<what>, by <merge>" <line>...   a change that is meant: these lines of the file become the new build's, with the reason beside
    ledger.py map <build> [line]...                   which rows each line carries, with the share of its instructions, into ledger-map.tsv

<build>: a folder with bin/vs-driver and bin/circuit-spice (or one of them: the lines of the other are left out), or a file that `record` wrote.
Build the `command` lines' program as the gate does, `programs -Dmodels=all`: with four models a line of the reader is 1% off, and a baseline renewed from it stops the gate (28 December).

*Instructions* (user space, one worker) repeat to a millionth at any load, so they see what a clock on a busy machine cannot. Red: off by over `MORE`, up or down. Where several
threads run they spin while they wait, so there the counts and the answers alone are compared, and a deck as a user types it is counted once more on one thread.
Fewer is as suspicious as more: who takes out a prefetch, a copy that brings data together or a pack by tiles counts less and runs slower. The clock decides. What a card saves
is in no counter either: its lines are the clock's, and `CUDA_VISIBLE_DEVICES=0` asks for them. *Counts* (steps, iterations, factors,
solves, evaluations), what the command prints, *memory* (the peak, over `ROOM` more) and *faults* (the pages first touched, the same share: what the kernel does for a run, which no instruction of ours shows) must stay, and the bytes of the answers. *Clock*: red where new over old is off by over `SLOWER` more than the old one's own copy is.
What each red line may have lost is printed after it: its rows, the largest share first. A line of a held-out circuit has counts alone and names nothing.
Decks: those of `ledger/`, written there or made by its decks.py, then of $LEDGER_DECKS: the folder that research/coverage writes (ngspice's `.cir` beside ours), the testbed's circuits and `unlike/`, sized decks of ESpice's suite with every width and capacitor its own (`size.py` there). `command` lines run circuit-spice with
nothing but the deck, as a user types it: what only an option brings has not arrived; `check` lines read and build a large deck and run nothing, for beside a run the reader's work hardly shows. $LEDGER_KIT: SkyWater's kit. Needs `perf`; for `map` llvm-symbolizer too.
"""
import collections
import concurrent.futures
import glob
import hashlib
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "ledger"))
import decks  # noqa: E402
ROOT = os.path.dirname(os.path.dirname(HERE))
DECKS = [os.path.join(HERE, "ledger"), *os.environ.get("LEDGER_DECKS", "/home/omare/Documents/Projects/Ongoing/spice-work/coverage/decks:/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/decks:/home/omare/Documents/Projects/Ongoing/spice-work/unlike").split(":")]
KIT = os.environ.get("LEDGER_KIT", os.path.expanduser("~/.ciel/sky130A"))
MORE, ROOM, SLOWER = 0.005, 0.05, 0.02
READING = 0.01  # of the lines that only read a deck
SMALL = 64  # MB: under it a peak hangs on which page came first
FEW = 16_000  # faults: as many pages
SAMPLES = 20_000
AT_ONCE = 6  # programs side by side
# Runs a command and writes the peak memory of what it waited for, and its faults: a child starts with its parent's peak, and this file's parent may just have read a large deck.
# Without huge pages (prctl 41, which children keep): how many the kernel has to give is chance, and made 45 to 71 MB of one and the same run.
WATCH = """import ctypes, resource, subprocess, sys
assert ctypes.CDLL(None).prctl(41, 1, 0, 0, 0) == 0
resource.setrlimit(resource.RLIMIT_CPU, (600, 600))  # a run that has lost its end is red, and neither holds the machine nor fills it
resource.setrlimit(resource.RLIMIT_DATA, (12 << 30, 12 << 30))  # mapped, not used: a grid of a million nodes maps 7 to 10 GB for the 4 it touches
code = subprocess.run(sys.argv[2:]).returncode
used = resource.getrusage(resource.RUSAGE_CHILDREN)
open(sys.argv[1], "w").write(f"{used.ru_maxrss} {used.ru_minflt}")
sys.exit(code)"""
SHOWN = 8  # rows named after a red line


def tool(name):
    """A program of the path, else the newest of the nix store."""
    found = shutil.which(name) or next(iter(sorted(glob.glob(f"/nix/store/*/bin/{name}"), key=os.path.getmtime, reverse=True)), None)
    return found or sys.exit(f"no {name} here")


def lines(asked=()):
    """The ledger's lines: name, program, deck, words, and whether the circuit is held out."""
    held = {row.split("\t")[0] for row in open(os.path.join(ROOT, "research", "coverage", "circuits.tsv")) if row.split("\t")[2] == "holdout"}
    for row in open(os.path.join(HERE, "ledger.tsv")):
        if row.startswith("#") or not row.strip():
            continue
        name, program, deck, words = (row.rstrip("\n").split("\t") + ["", "", ""])[:4]
        if not asked or name in asked:
            card = "evaluate=cuda" in words
            if not card or os.environ.get("CUDA_VISIBLE_DEVICES", "0"):  # busy.sh hides the card from whoever does not ask for it
                yield {"name": name, "program": program, "deck": deck, "words": words.split(), "held": deck.split(".")[0] in held, "card": card,
                       "several": any(word.startswith("workers=") and word != "workers=1" for word in words.split())}


def typed(deck, folder, whole):
    """A deck as a user types it: `KIT` is SkyWater's kit, and the analysis and the nodes of a `.control` block, which the command does not run, are cards. `whole`: with every element run,
    for a line that guards what a circuit of equal parts would else never reach."""
    text = open(deck).read()
    if whole:
        title, rest = text.split("\n", 1)
        text, deck = f"{title}\n.option fold=0\n{rest}", os.path.join(folder, "whole.cir")
        open(deck, "w").write(text)
    if "\n.control" not in text and "KIT" not in text:
        return deck
    body, _, block = text.replace("KIT", KIT).partition("\n.control")
    asked = [f".{row}" for row in block.split("\n") if re.match(r"(op|dc|ac|tran|noise)\b", row)]
    nodes = re.search(r"(?m)^wrdata \S+ (.*)$", block)
    printed = [f".print {asked[0].split()[0][1:]} {nodes[1]}"] if nodes and asked and asked[0] != ".op" else []
    made = os.path.join(folder, "deck.cir")
    open(made, "w").write("\n".join([body, *asked, *printed]) + ("\n.end\n" if block else ""))
    return made


def command(line, build, folder):
    """The words that run a line, and the file its answers go to."""
    if line["deck"] in decks.MADE:
        with open(os.path.join(folder, line["deck"]), "w") as file:
            file.write(decks.MADE[line["deck"]]())
    deck = next((path for path in (os.path.join(place, line["deck"]) for place in (folder, *DECKS)) if os.path.exists(path)), None) or sys.exit(f"no deck {line['deck']}")
    out, words = os.path.join(folder, "out"), {word.split("=")[0]: word for word in ["workers=1", "repeats=1", *line["words"]]}
    if line["program"] == "driver":
        return [os.path.join(build, "bin", "vs-driver"), deck, out, *words.values()], out
    if line["program"] == "check":
        return [os.path.join(build, "bin", "circuit-spice"), "check", deck], out
    return [os.path.join(build, "bin", "circuit-spice"), typed(deck, folder, "fold=0" in line["words"]), *(word for word in line["words"] if word != "fold=0"), f"out={out}"], out


def seen(line):
    """The surroundings of a run, the same whoever calls: a program walks through its environment at the start, three instructions a byte, 0.4% of a small line. A card's driver is found by its path.
    Nobody's calibration is in that home, or a typed deck would run on the card that its owner measured (DECISIONS CH1); it is as long as the baseline's."""
    return {"HOME": "/dev/null/x", "PATH": "/usr/bin"} | ({"LD_LIBRARY_PATH": "/run/opengl-driver/lib", "CUDA_VISIBLE_DEVICES": "0"} if line["card"] else {})


def has(build, line):
    return os.path.exists(os.path.join(build, "bin", "vs-driver" if line["program"] == "driver" else "circuit-spice"))


def told(line, out, printed):
    """What must not move: the driver's counts, or what the command prints; and a short sum of the answers."""
    # A deck of several analyses or steps writes a file a plot: `out`, `out.2`, `out.3`, ...
    plots = sorted(glob.glob(out + ".*"), key=lambda path: int(path.rsplit(".", 1)[1]))
    text = b"".join(open(path, "rb").read() for path in [out, *plots] if os.path.exists(path))
    if line["program"] != "driver":
        printed = re.sub(r"(?m)^(about|between) .* on \d+ threads?.*$", "", printed)  # how long it will take and on how many, as this machine is just now
        printed = re.sub(r"(?m)^up to \d+ runs at a time$", "up to 32 runs at a time", printed)  # as many as there are processors free: fewer while a clock holds some
        return {"prints": hashlib.sha1(printed.encode()).hexdigest()[:12]}, hashlib.sha1(text).hexdigest()[:12]
    head = [row for row in text.decode().split("\n") if row and not row.startswith(("row ", "columns ", "parse_ns", "build_ns", "run_ns", "workers", "plan"))]
    counts = {}
    for row in head:  # `evaluation` has a line a model
        if re.match(r"(status|unknowns|iterations|steps|krylov|continuation|evaluation)\b", row):
            word, _, rest = row.partition(" ")
            counts[word] = f"{counts[word]}, {rest}" if word in counts else rest
    return counts, hashlib.sha1("\n".join(row for row in text.decode().split("\n") if row.startswith("row ")).encode()).hexdigest()[:12]


def once(line, build, more=()):
    """One run: its instructions, its peak memory in MB, its counts, the sum of its answers."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        words, out = command(line, build, folder)
        stat, peak = os.path.join(folder, "stat"), os.path.join(folder, "peak")
        done = subprocess.run([sys.executable, "-I", "-c", WATCH, peak, tool("perf"), "stat", "-x,", "-o", stat, "-e", "instructions:u", *words, *more],
                              capture_output=True, text=True, errors="replace", cwd=folder, env=seen(line))
        counts, answers = told(line, out, done.stdout)
        found = re.search(r"^(\d+),,instructions", open(stat).read(), re.M) if os.path.exists(stat) else None
        if not found or int(found[1]) == 0:
            raise RuntimeError(f"{line['name']}: {words[0]} did not run: {done.stderr[-300:]}")
        room, faults = map(int, open(peak).read().split())
        return {"instructions": int(found[1]), "memory": room / 1024, "faults": faults, "counts": counts | {"exit": done.returncode}, "answers": answers}


def measure(line, build):
    """What the ledger compares of a line. Threads that wait spin, so where several run no instruction is counted; a deck as a user types it runs once more on one thread for that."""
    found = once(line, build)
    if line["program"] != "command":
        return found | {"instructions": None} if line["several"] else found
    alone = once(line, build, ["threads=1"])
    same = {} if alone["answers"] == found["answers"] else {"on one thread": alone["answers"]}
    return alone | {"counts": found["counts"] | same, "answers": found["answers"]}


def record(build, asked=()):
    """Every line's measures, those on the card one at a time."""
    if os.path.isfile(build):
        kept = json.load(open(build))["lines"]
        return {name: kept[name] for name in kept if not asked or name in asked}
    mine = [line for line in lines(asked) if has(build, line)]
    with concurrent.futures.ThreadPoolExecutor(AT_ONCE) as pool:
        kept = dict(zip((line["name"] for line in mine if not line["card"]), pool.map(lambda line: measure(line, build), (line for line in mine if not line["card"]))))
    return kept | {line["name"]: measure(line, build) for line in mine if line["card"]}


def expect(path, new, why, asked):
    """Takes `asked` lines of `new` into the recorded baseline, so that the next red is a new one. It says what it overwrites, and writes nothing where answers or counts are others and the reason does not speak of them."""
    baseline = json.load(open(path))
    made = record(new, asked)
    moved = [name for name, found in made.items() if name in baseline["lines"] and any(baseline["lines"][name][what] != found[what] for what in ("answers", "counts"))]
    for name, found in made.items():
        old = baseline["lines"].get(name, {})
        share = f"{100 * (found['instructions'] / old['instructions'] - 1):+.2f}%" if old.get("instructions") and found["instructions"] else "new" if not old else "not counted"
        print(f"{name:34} {share:>12}{'  OTHER ANSWERS OR COUNTS' if name in moved else ''}")
    if moved and "answer" not in why:
        sys.exit(f"nothing written: {', '.join(moved)} answer otherwise or count otherwise. Where that is meant, the reason says what became of the answers")
    for name, found in made.items():
        baseline["lines"][name] = found | {"expected": "; ".join(filter(None, (baseline["lines"].get(name, {}).get("expected"), why)))}
    with open(path, "w") as file:
        json.dump(baseline, file, indent=1)


def commit_of(build):
    """What a build was made from: a baseline's own word, else the file `commit` that its folder holds."""
    if os.path.isfile(build):
        return json.load(open(build))["commit"]
    path = os.path.join(build, "commit")
    return open(path).read().split()[0] if os.path.exists(path) else "a build that does not say its commit"


def carried():
    """Per line its rows of the register with the share of the line's instructions in them, the largest first."""
    path, rows = os.path.join(HERE, "ledger-map.tsv"), collections.defaultdict(list)
    for row in open(path) if os.path.exists(path) else ():
        if not row.startswith("#"):
            name, share, what = row.rstrip("\n").split("\t")
            rows[name].append((float(share), what))
    return {name: sorted(found, reverse=True) for name, found in rows.items()}


def blame(line, rows):
    for share, what in rows.get(line["name"], [])[:0 if line["held"] else SHOWN]:
        print(f"      {100 * share:5.1f}%  {what}")


def counts(old, new, asked):
    was, now, rows, red = record(old, asked), record(new, asked), carried(), 0
    both, bare = was.keys() & now.keys(), now.keys() - was.keys()
    if bare or not both:
        sys.exit(f"no judgement: {commit_of(old)} has no baseline for {', '.join(sorted(bare)) or 'any line that ran'}. Record one (baseline.sh), or name the lines to be judged.")
    print(f"{commit_of(new)} against {commit_of(old)}")
    for line in lines(asked):
        a, b = was.get(line["name"]), now.get(line["name"])
        if not a or not b:
            continue
        said = [f"{key} {a['counts'].get(key)} to {b['counts'].get(key)}" for key in sorted({*a["counts"], *b["counts"]}) if a["counts"].get(key) != b["counts"].get(key)]
        uncounted = line["held"] or a["instructions"] is None
        if os.path.isdir(new) and not line["card"] and not line["held"] and abs(max(b["memory"], SMALL) / max(a["memory"], SMALL) - 1) > ROOM:
            b["memory"] = statistics.median(measure(line, new)["memory"] for _ in range(5))  # one program's peaks lie 3 to 4% apart, with the same faults: 70.3 to 72.6 MB in twelve runs
        more, room = 0 if uncounted else b["instructions"] / a["instructions"] - 1, 0 if line["card"] else max(b["memory"], SMALL) / max(a["memory"], SMALL) - 1  # beside a card most of it is its driver's, and moves by a tenth
        said += [f"answers {a['answers']} to {b['answers']}"] * (a["answers"] != b["answers"])
        if not line["held"]:
            faults = 0 if line["card"] or "faults" not in a else max(b["faults"], FEW) / max(a["faults"], FEW) - 1  # a baseline from before 28 December has none
            said += [f"faults {a.get('faults')} to {b['faults']}"] * (abs(faults) > ROOM)
            said += [f"memory {a['memory']:.0f} to {b['memory']:.0f} MB"] * (abs(room) > ROOM) + ["ask the clock"] * (abs(more) > (READING if line["program"] == "check" else MORE))
        bad = bool(said)
        if "expected" in a:
            said.append(f"(expected, and in the baseline: {a['expected']})")
        print(f"{'RED ' if bad else 'ok  '} {line['name']:34} instructions {'not compared' if uncounted else f'{100 * more:+.2f}%'}  {'; '.join(said) or 'answers ' + b['answers']}", flush=True)
        if bad:
            red += 1
            blame(line, rows)
    print(f"{red} red of {len(both)} lines")
    return red > 0


def clock(old, new, asked):
    """The least of a process's repeats, in turns with a fresh copy of each program (one file keeps its pages, and unlucky ones cost up to 1.39 times)."""
    rows, red, cores = carried(), 0, os.environ.get("CPUS", "4-7")
    for line in lines(asked):
        if line["held"] or not has(old, line) or not has(new, line):
            continue
        took = {side: [] for side in ("old", "new", "copy")}
        with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
            for turn in range(3 if line["card"] else 9):
                for side in (("old", "new", "copy") if turn % 2 == 0 else ("copy", "new", "old")):
                    words, out = command(line, new if side == "new" else old, folder)
                    os.makedirs(os.path.join(folder, side), exist_ok=True)  # its own name stays: the one binary runs the program it is named after
                    words[0] = shutil.copy(words[0], os.path.join(folder, side))
                    done = subprocess.run([tool("taskset"), "-c", cores, sys.executable, "-I", "-c",
                                           "import subprocess,sys,time; t=time.perf_counter(); c=subprocess.run(sys.argv[1:],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode; print(time.perf_counter()-t); sys.exit(c)", *words],
                                          capture_output=True, text=True, cwd=folder, env=seen(line))
                    if done.returncode:
                        sys.exit(f"{line['name']}: the {side} program ended with {done.returncode}, so nothing was timed")
                    ran = re.search(r"^run_ns (.*)$", open(out).read(), re.M) if line["program"] == "driver" and os.path.exists(out) else None
                    took[side].append(min(map(int, ran[1].split())) * 1e-9 if ran else float(done.stdout))
        ratio = statistics.median(b / statistics.mean((a, c)) for a, b, c in zip(took["old"], took["new"], took["copy"]))
        own = statistics.median(c / a for a, c in zip(took["old"], took["copy"]))
        bad = ratio > 1 + SLOWER + abs(own - 1)
        print(f"{'RED ' if bad else 'ok  '} {line['name']:34} {statistics.median(took['old']) * 1e3:9.2f} to {statistics.median(took['new']) * 1e3:9.2f} ms  {ratio:.3f}, the old one's copy {own:.3f}", flush=True)
        if bad:
            red += 1
            blame(line, rows)
    print(f"{red} red")
    return red > 0


def register():
    """Of each row of the register the (file, function) pairs that are its code."""
    sys.path.insert(0, os.path.join(ROOT, "docs"))
    import optimizations
    for row in optimizations.rows():
        places = {(path.removeprefix("src/"), word.strip().split(".")[-1]) for path, words in re.findall(r"`([^`]+)`: ([^;`]+)", row["Where"]) for word in words.split(",")}
        yield optimizations.bare_name(row["Name (record)"]), places


def function(name):
    """The name a function has in its file: without the types it is made for and the compiler's own number."""
    name = re.sub(r"__\w+?_\d+$", "", name)
    while "(" in name:
        shorter = re.sub(r"\([^()]*\)", "", name)
        if shorter == name:
            break
        name = shorter
    return name.split(".")[-1]


def sampled(line, build):
    """A line's samples, one every so many instructions: each address's weight, and its (file, function) pairs, the inlined ones and those around them."""
    total = max(once(line, build)["instructions"], 10_000_000)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        words, _ = command(line, build, folder)
        data = os.path.join(folder, "data")
        hits = collections.Counter()
        for _ in range(5):  # the kernel gives all perfs together a small room for their buffers, so one of several may be refused
            subprocess.run([tool("perf"), "record", "-q", "-m", "16", "-e", "instructions:u", "-c", str(max(total // SAMPLES, 5003) | 1), "-o", data, *words], capture_output=True, cwd=folder)
            hits = hits or collections.Counter(subprocess.run([tool("perf"), "script", "-i", data, "-F", "ip"], capture_output=True, text=True).stdout.split())
        if not hits:
            sys.exit(f"{line['name']}: no sample")
        said = subprocess.run([tool("llvm-symbolizer"), f"--obj={words[0]}", "--inlines", "--functions=linkage", "--output-style=JSON"],
                              input="".join(f"0x{ip}\n" for ip in hits), capture_output=True, text=True).stdout
    stacks = []
    for count, found in zip(hits.values(), said.splitlines()):
        frames = [frame for frame in json.loads(found).get("Symbol", []) if "/src/" in frame["FileName"]]
        stacks.append((count / hits.total(), {(frame["FileName"].rsplit("/src/", 1)[-1], function(frame["FunctionName"])) for frame in frames}))
    return stacks


def mapped(build, asked):
    """Writes ledger-map.tsv: per line every row of the register whose code holds at least `MORE` of the line's instructions."""
    rows, out = list(register()), []
    mine = [line for line in lines(asked) if has(build, line) and not line["held"]]
    with concurrent.futures.ThreadPoolExecutor(AT_ONCE) as pool:
        samples = list(pool.map(lambda line: sampled(line, build), mine))
    for line, stacks in zip(mine, samples):
        for name, places in rows:
            share = sum(weight for weight, frames in stacks if frames & places)
            if share >= MORE:  # what holds less cannot turn a line red by growing to twice its size
                out.append((line["name"], share, name))
    kept = [row for row in open(os.path.join(HERE, "ledger-map.tsv"))] if asked and os.path.exists(os.path.join(HERE, "ledger-map.tsv")) else []
    names = {line["name"] for line in mine}
    with open(os.path.join(HERE, "ledger-map.tsv"), "w") as file:
        file.write("# Written by `ledger.py map`: line of the ledger, the share of its instructions in the row's functions, row of docs/OPTIMIZATIONS.md.\n")
        file.writelines(row for row in kept if not row.startswith("#") and row.split("\t")[0] not in names)
        file.writelines(f"{name}\t{share:.4f}\t{what}\n" for name, share, what in sorted(out, key=lambda row: (row[0], -row[1])))
    seen = {what for _, _, what in out}
    print(f"{len(mine)} lines carry {len(seen)} of {len(rows)} rows")


def main():
    words = [os.path.abspath(word) if at in (1, 2) and os.path.exists(word) else word for at, word in enumerate(sys.argv[1:])]
    if len(words) < 2 or words[0] not in ("counts", "clock", "record", "map", "expect"):
        sys.exit(__doc__)
    if words[0] == "clock" and "CPUS" not in os.environ or words[0] != "clock" and "BUSY_SLOT" not in os.environ:
        sys.exit("a clock goes through timed.sh, everything else through busy.sh: outside them it runs on the cores that others' clocks hold")
    if words[0] == "record":
        json.dump({"commit": commit_of(words[1]), "lines": record(words[1], words[2:])}, sys.stdout, indent=1)
        return 0
    if words[0] == "expect":
        return expect(words[1], words[2], words[3], words[4:]) if len(words) > 4 else sys.exit("which lines, and why?")
    if words[0] == "map":
        return mapped(words[1], words[2:]) or 0
    return {"counts": counts, "clock": clock}[words[0]](words[1], words[2], words[3:])


if __name__ == "__main__":
    sys.exit(main())
