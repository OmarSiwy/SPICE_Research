#!/usr/bin/env python3
"""A card against its host with one program, the same on every machine that has a card.

    python3 -I clocks.py run <vs-driver> <folder> [only=deck,...] [on=card4,card8,host4,host8] [turns=3]     appends to <folder>/clocks.txt
    python3 -I clocks.py answers <vs-driver> <folder> [only=deck,...]      the card's points and volts against the host's window of the same steps
    python3 -I clocks.py table <clocks.txt>...                             medians, and the card over the host
    python3 -I clocks.py runs <circuit-spice> <folder> [only=deck,...] [turns=3] [runs=17]
                                                                           a Monte Carlo with one, two, four and eight runs at once on the card, against
                                                                           the host on every core; whether each run has its bytes at every count.
                                                                           A count brings as many workers, who also write the files

A deck that is not in the folder is made there from what the repository holds, and layout_rw reads its own word back. "card4" is a card beside
four cores, "host8" the host alone as its planner has it on eight. A side's turn is a process of its own, two runs in it, the first of which opens the card; the two long
decks get one turn of one run. The driver folds nothing. On the desk this goes through `timed.sh all`, a deck or two at a time: it stops everybody."""
import hashlib, lzma, os, re, statistics, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..", "..")
STORED = ["digital_pll_use", "caravel_clocking_use", "logic_10k", "sram_10k", "layout_100k"]
# The paper's chains of ASAP7's transistors, 4,000 of them and ten times as many; and layouts as FinFETs.
DECKS = ["digital_pll_use", "caravel_clocking_use", "logic_10k", "sram_10k", "asap7_2000", "asap7_20000", "fin_digital_pll_use", "fin_logic_10k", "layout_100k", "fin_layout_100k", "layout_rw"]
LONG = ("layout_rw", "fin_layout_100k")
CARD = ["linear=held_factor", "window=12", "evaluate=cuda"]
HOST_WINDOW = ["linear=held_factor", "window=12", "bypass=none"]


def python(*words):
    subprocess.run([sys.executable, "-I", *words], check=True, stdout=subprocess.DEVNULL)


def made(folder, name):
    """The deck's path; writes it, and what it is made of, where it is missing."""
    path = os.path.join(folder, name + ".txt")
    if os.path.exists(path):
        return path
    if name in STORED:
        text = lzma.open(os.path.join(HERE, "core", "paid", "decks", name + ".txt.xz")).read()
        open(path, "wb").write(text)
    elif name == "layout_rw":
        python(os.path.join(HERE, "core", "ram128.py"), made(folder, "layout_100k"), path)
    elif name.startswith("asap7_"):
        python(os.path.join(ROOT, "research", "finfet", "chain.py"), name.split("_")[1], folder, "none.osdi")
    else:
        python(os.path.join(ROOT, "research", "tran", "finfets.py"), made(folder, "asap7_2000"), folder, made(folder, name.removeprefix("fin_")))
    return path


def ran(driver, folder, name, cores, repeats, pins):
    """One process: its times in seconds, its status, its steps, and the file of its answers."""
    answers = os.path.join(folder, "answers.txt")
    if os.path.exists(answers):
        os.remove(answers)
    done = subprocess.run(["taskset", "-c", os.environ.get("CPUS") if cores <= 4 and "CPUS" in os.environ else f"0-{cores - 1}", driver, made(folder, name), answers, f"workers={cores}", f"repeats={repeats}", *pins], capture_output=True, text=True)
    text = open(answers).read() if os.path.exists(answers) else ""
    status = re.search(r"^status (\S+)", text, re.M)
    if done.returncode or not status or status[1] != "complete":
        why = re.search(r"^refused .*", text, re.M)
        return None, (why[0] if why else (done.stderr.strip().splitlines() or ["no word"])[-1])[:200], "", answers
    steps = re.search(r"^steps accepted (\d+) rejected (\d+).* rounds (\d+)", text, re.M)
    rows = hashlib.sha256("".join(re.findall(r"^row .*\n", text, re.M)).encode()).hexdigest()[:16]
    return [int(ns) / 1e9 for ns in re.search(r"^run_ns (.*)$", text, re.M)[1].split()], f"{steps[1]}+{steps[2]} steps {steps[3]} rounds", rows, answers


def netlist(folder, name, runs):
    """The deck as `circuit-spice` reads it, its supply drawn anew for each of `runs` runs."""
    path = os.path.join(folder, f"{name}_mc{runs}.cir")
    if os.path.exists(path):
        return path
    size, out = {}, [name]
    for at, line in enumerate(open(made(folder, name))):
        w = line.split()
        if w[0] == "card":
            split = w.index("parameters")
            size[w[1]] = " ".join(w[5:split])
            out.append(f".model {w[1]} {'pmos' if 'type=-1.0' in w else 'nmos'} level=54 " + " ".join(v for v in w[split + 1:] if not v.startswith("type=")))
        elif w[0] == "m":
            out.append(f"m{at} {' '.join(w[2:6])} {w[1]} {size[w[1]]} m={w[6] if len(w) > 6 else 1}")
        elif w[0] == "x":
            out.append(f"m{at} {' '.join(w[3:7])} {w[1]} {size[w[1]]} m={w[2]}")
        elif w[0] == "vdc":
            out.append(f"v{at} {w[1]} {w[2]} " + (f"{{{w[3]}*agauss(1,0.02,1)}}" if w[1] == "vdd" else w[3]))
        elif w[0] == "vpulse":
            out.append(f"v{at} {w[1]} {w[2]} pulse({' '.join(w[3:])})")
        elif w[0] in "rc":
            out.append(f"{w[0]}{at} {' '.join(w[1:])}")
        elif w[0] in ("nodeset", "start") and w[1] != "vdd":
            out.append(f".{'ic' if w[0] == 'start' else 'nodeset'} v({w[1]})={w[2]}")
        elif w[0] == "tran":
            out.append(" ".join([".tran", *w[1:]]))
        elif w[0] == "watch":
            out.append(".save " + " ".join(f"v({node})" for node in w[1:]))
    open(path, "w").write("\n".join([*out, f".mc {runs}", ".end", ""]))
    return path


def side_by_side(program, folder, names, turns, runs):
    cores = len(os.sched_getaffinity(0))
    sides = [(f"{n} at once", ["evaluate=cuda", f"threads={n}"]) for n in (1, 2, 4, 8) if n <= cores] + [(f"host, {cores} cores", ["evaluate=cpu", f"threads={cores}"])]
    for name in names:
        took, seen = {}, {}
        for turn in range(turns):
            for side, words in sides[turn % len(sides):] + sides[:turn % len(sides)]:
                with tempfile.TemporaryDirectory(dir=folder) as room:
                    began = time.perf_counter()
                    done = subprocess.run([program, netlist(folder, name, runs), "out=" + os.path.join(room, "o"), *words], capture_output=True, text=True)
                    took.setdefault(side, []).append(time.perf_counter() - began)
                    if done.returncode or "the processor ran this" in done.stdout + done.stderr:
                        sys.exit(f"{name}, {side}: {(done.stdout + done.stderr)[-300:]}")
                    files = sorted(os.listdir(room), key=lambda file: (len(file), file))
                    assert len(files) == runs, files
                    seen[side] = [open(os.path.join(room, file), "rb").read() for file in files]
        first, host = seen[sides[0][0]], seen[sides[-1][0]]
        same = all(seen[side] == first for side, _ in sides[:-1])
        volts = lambda text: [[float(v) for v in line.split(b",")[1:]] for line in text.splitlines()[1:]]
        apart = max(abs(a - b) for x, y in zip(first, host) for p, q in zip(volts(x), volts(y)) for a, b in zip(p, q))
        middle = {side: statistics.median(times) for side, times in took.items()}
        print(f"{name}, {runs} runs: " + ", ".join(f"{side} {t:.2f} s" for side, t in middle.items()) + f"; the best on the card over one at a time {min(middle[s] for s, _ in sides[:-1]) / middle[sides[0][0]]:.2f}, over the host "
              f"{min(middle[s] for s, _ in sides[:-1]) / middle[sides[-1][0]]:.2f}; bytes at every count {'the same' if same else 'OTHER'}, at most {apart:.1e} V from the host", flush=True)


def table_of(path):
    return [[float(v) for v in line.split()[1:]] for line in open(path) if line.startswith("row ")]


def main():
    what, *words = sys.argv[1:]
    given = dict(word.split("=", 1) for word in words if "=" in word)
    plain = [word for word in words if "=" not in word]
    if what == "table":
        return table(plain)
    driver, folder = os.path.abspath(plain[0]), os.path.abspath(plain[1])
    os.makedirs(folder, exist_ok=True)
    if what == "runs":
        return side_by_side(driver, folder, given.get("only", "digital_pll_use,caravel_clocking_use,logic_10k,sram_10k").split(","), int(given.get("turns", 3)), int(given.get("runs", 17)))
    names = given.get("only", ",".join(DECKS)).split(",")
    if what == "answers":
        for name in names:
            _, there, rows, path = ran(driver, folder, name, 4, 1, CARD)
            card = table_of(path) if rows else []
            again = ran(driver, folder, name, 4, 1, CARD)[2]
            if name == "layout_rw" and rows:
                print(subprocess.run([sys.executable, "-I", os.path.join(HERE, "core", "ram128.py"), "read", path], capture_output=True, text=True).stdout.splitlines()[-1])
            _, here, own, path = ran(driver, folder, name, 4, 1, HOST_WINDOW)
            host = table_of(path) if own else []
            apart = max((abs(a - b) for x, y in zip(card, host) for a, b in zip(x[1:], y[1:])), default=float("nan"))
            print(f"{name}: card {there}, host's window {here}; {len(card)} and {len(host)} points, at most {apart:.2e} apart; the card's bytes twice {'the same' if rows and rows == again else 'OTHER'} {rows}", flush=True)
        return
    log = open(os.path.join(folder, "clocks.txt"), "a")
    def say(text):
        print(text, flush=True); print(text, file=log, flush=True)
    card = subprocess.run(["nvidia-smi", "--query-gpu=name,driver_version", "--format=csv,noheader"], capture_output=True, text=True).stdout.strip()
    say(f"# {card}; {re.search(r'model name.*: (.*)', open('/proc/cpuinfo').read())[1]}; driver {hashlib.sha256(open(driver, 'rb').read()).hexdigest()[:12]}")
    sides = given.get("on", "card4,card8,host4,host8").split(",")
    for name in names:
        long = name in LONG
        for turn in range(1 if long else int(given.get("turns", 3))):
            for side in sides[turn % len(sides):] + sides[:turn % len(sides)]:
                times, steps, rows, _ = ran(driver, folder, name, int(side[4:]), 1 if long else 2, CARD if side.startswith("card") else [])
                say(f"@ {name} {side} " + (" ".join(f"{t:.4f}" for t in times) + f" s, {steps}, {rows}" if times else f"NO ANSWER {steps}"))


def table(paths):
    """The median of the runs after a process's first, or of the first where there is no other."""
    first, later, lost = {}, {}, []
    for path in paths:
        for line in open(path):
            row = re.match(r"@ (\S+) (\S+) ([\d. ]+) s,", line)
            if row:
                times = [float(t) for t in row[3].split()]
                first.setdefault((row[1], row[2]), []).append(times[0])
                later.setdefault((row[1], row[2]), []).extend(times[1:] or times)
            elif line.startswith("@"):
                lost.append(line.strip())
    print(f"{'seconds':>21} {'card4':>8} {'card8':>8} {'host4':>8} {'host8':>8}   card/host at 4 and 8, and a process's first run")
    for name in dict.fromkeys(key[0] for key in later):
        at = lambda of, side: statistics.median(of[name, side]) if (name, side) in of else float("nan")
        print(f"{name:>21} " + " ".join(f"{at(later, s):8.3f}" for s in ("card4", "card8", "host4", "host8"))
              + "   " + " ".join(f"{at(later, 'card' + c) / at(later, 'host' + c):.2f}" for c in "48") + "  " + " ".join(f"{at(first, 'card' + c) / at(first, 'host' + c):.2f}" for c in "48"))
    print("\n".join(lost))


if __name__ == "__main__":
    main()
