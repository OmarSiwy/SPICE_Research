#!/usr/bin/env python3
"""The trial of README.md: `main` with `budget` and `guess` out, one program against itself.

    python3 trial.py kinds <out.jsonl> [circuit]...   line 1 on circuits.tsv: every arm at the same 40 settings; surroundings as research/kinds/arms.py's, $TRIAL the program's folder
    python3 trial.py judge <out.jsonl>                line 1 judged, by research/kinds/judge.py
    python3 trial.py twelve <out.jsonl> [circuit]...  line 2 on the twelve circuits, as they come and unfolded: instructions on one core, the bytes on four, the error by final.py
    python3 trial.py ledger <folder>                  line 2 on the ledger's lines: a record with everything in and one without `budget`, for ledger.py counts
    timed.sh python3 trial.py clock <1 or 4> <turns> <out.jsonl> [variant]...   line 3, on the cores of $CPUS: the circuits of line 2 that meet the budget, unfolded, with everything in twice a turn and in an order drawn anew each turn
    python3 trial.py ratios <out.jsonl>...            line 3 judged
"""
import csv
import json
import multiprocessing
import os
import random
import statistics
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
KINDS = os.path.join(HERE, "../../kinds")
sys.dont_write_bytecode = True
OUT = {"budget": "budget", "guess": "guess", "both": "budget,guess"}
PAIRS = 40


def arms_of(arms):
    """ngspice's mode, where nothing replays, without the guess; replay pinned and no pin at all, each without the one, the other and both."""
    plain = {"A": arms.ARMS["A"], "C": arms.ARMS["C"], "U": ()}
    return plain | {f"{name} {out}": (*pins, f"leave={words}") for name, pins in plain.items() for out, words in OUT.items() if name != "A" or out == "guess"}


def kinds(path, names):
    sys.path.insert(0, KINDS)
    os.environ["DRIVER"] = os.path.join(HERE, "leaving.sh")
    import arms
    multiprocessing.set_start_method("fork")
    own = arms_of(arms)
    arms.ARMS = own | {"care": arms.A}
    had = {json.loads(line)["circuit"] for line in open(path)} if os.path.exists(path) else set()
    with multiprocessing.Pool(arms.JOBS) as pool:
        for name in names or [r["circuit"] for r in arms.TABLE if r["kind"] != "meyer"]:
            if name in had:
                continue
            jobs = [(name, "care", 1.), *((name, arm, .999 + .002 * k / (PAIRS - 1)) for k in range(PAIRS) for arm in own)]
            rows = pool.map(arms.one, jobs, 1)
            with open(path, "a") as file:
                file.write("".join(json.dumps(r) + "\n" for r in rows))
            print(name, len(rows), "runs,", f"{sum(r['seconds'] for r in rows):.0f} s,", sum("refused" in r for r in rows), "refused", flush=True)


def judge(path):
    """judge.py with this trial's pairs of arms, and the circuits with inner nodes as a kind like the others."""
    sys.path.insert(0, KINDS)
    import judge as shared
    rows = list(csv.DictReader(open(os.path.join(KINDS, "circuits.tsv")), delimiter="\t"))
    with tempfile.TemporaryDirectory() as folder:
        with open(os.path.join(folder, "circuits.tsv"), "w") as file:
            table = csv.DictWriter(file, rows[0], delimiter="\t")
            table.writeheader()
            table.writerows(r | {"kind": r["kind"].replace("nodes", "inner")} for r in rows)
        shared.HERE = folder
        shared.RATIOS = [(f"without {out}, {what}", f"{arm} {out}", arm) for arm, what in (("A", "ngspice's mode"), ("C", "replay pinned"), ("U", "no pin")) for out in OUT if arm != "A" or out == "guess"]
        sys.argv = ["judge.py", path, *sys.argv[3:]]
        shared.main()


def of_the_record():
    """leave.py's runs with this trial's program."""
    sys.path.insert(0, os.path.join(HERE, ".."))
    import leave
    leave.program = lambda variant: os.environ["TRIAL"] + "/bin/circuit-spice"
    return leave


def forms(leave, circuit, folder):
    """The folder of a circuit as it comes, and of the same with every element run."""
    deck = leave.final.deck_of(leave.final.beside(leave.path_of(circuit)))
    title, rest = deck.split("\n", 1)
    for form, text in (("as it comes", deck), ("unfolded", f"{title}\n.option fold=0\n{rest}")):
        here = os.path.join(folder, form.replace(" ", "_"))
        os.makedirs(os.path.join(here, circuit), exist_ok=True)
        open(os.path.join(here, circuit, "deck.cir"), "w").write(text)
        yield form, here


def twelve(path, circuits):
    leave = of_the_record()
    for circuit in circuits or leave.CIRCUITS:
        with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="trial.") as folder:
            for form, here in forms(leave, circuit, folder):
                full = None
                for variant in ("", "budget"):
                    one = leave.once(circuit, variant, 1, here, count=True)
                    line = {"circuit": circuit, "form": form, "variant": variant, "one": one, "judged": leave.judged(circuit, here)[0]}
                    line["four"] = leave.once(circuit, variant, 4, here)
                    full = full or line
                    with open(path, "a") as file:
                        file.write(json.dumps(line) + "\n")
                    error, own = (r["judged"] and r["judged"]["error"] and r["judged"]["error"][1] for r in (line, full))
                    print(f"{circuit:20} {form:12} {variant or 'full':7} {one['instructions'] / 1e9:9.3f} G, {one['instructions'] / full['one']['instructions']:.4f}, error {error} of {own},",
                          f"wrong {leave.final.wrong(line['judged'], full['judged'])}, {one['hash']}{'' if one['hash'] == line['four'].get('hash') else ' OTHER BYTES ON FOUR'}", flush=True)


def ledger(folder):
    sys.path.insert(0, os.path.join(HERE, "../../audit"))
    import ledger as shared
    seen = shared.seen
    for name, words in (("full", ""), ("budget", "budget")):
        shared.seen = lambda line: seen(line) | {"LEAVE": words}
        with open(os.path.join(folder, name + ".json"), "w") as file:
            json.dump({"commit": name, "lines": shared.record(os.environ["TRIAL"])}, file)


MEET = ("logic_10k", "drawn_10k_2ns", "logic_10k_awake", "pll_settled", "filter_bank_1k.tran", "ring_10k.tran", "sram_10k.tran", "tran_chain_10k.tran")
FOLD = ("logic_10k_awake", "ring_10k.tran", "sram_10k.tran")  # as they come they are folded and nothing replays


def timed(leave, here, variant, on):
    """One run by a fresh copy of the program: seconds, and others' work beside it."""
    copy = leave.final.fresh(leave.program(variant), here + "/circuit-spice")
    env = {"HOME": here, "XDG_DATA_HOME": here, "PATH": "/usr/bin"} | ({"LEAVE": variant} if variant not in ("", "copy") else {})
    before, work, began = os.times(), leave.final.busy(on), time.perf_counter()
    subprocess.run(["taskset", "-c", on, copy, "deck.cir", "out=o.raw", "format=raw", f"threads={leave_count(on)}"], cwd=here, env=env, check=True, capture_output=True)
    took, after = time.perf_counter() - began, os.times()
    spent = after.children_user + after.children_system - before.children_user - before.children_system
    return {"seconds": took, "others": max(0.0, leave.final.busy(on) - work - spent) / took}


def leave_count(on):
    first, _, last = on.partition("-")
    return int(last or first) - int(first) + 1


def clock(cores, turns, path, variants):
    """In each turn every circuit once behind a run that counts for nothing, so that nobody starts on a slow processor, then all variants in an order of the turn's own."""
    leave, first = of_the_record(), int(os.environ["CPUS"].split("-")[0])
    on = str(first + 1) if cores == 1 else f"{first}-{first + cores - 1}"
    draw = random.Random(turns * cores + os.getpid())
    with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="trial.") as folder:
        places = {circuit: dict(forms(leave, circuit, os.path.join(folder, circuit)))["unfolded"] + "/" + circuit for circuit in MEET}
        for turn in range(turns):
            for circuit, here in places.items():
                if circuit == "drawn_10k_2ns" and turn % 3:
                    continue
                timed(leave, here, "", on)
                for variant in draw.sample(["", "copy", *variants], len(variants) + 2):
                    for _ in range(4):
                        found = timed(leave, here, variant, on)
                        if found["others"] <= leave.final.DISTURBED[0]:
                            break
                    with open(path, "a") as file:
                        file.write(json.dumps({"circuit": circuit, "cores": cores, "run": os.getpid(), "turn": turn, "variant": variant} | found) + "\n")


def ratios(paths):
    """A variant over the mean of the two runs with everything in, the median of the turns in which all were quiet; beside it one of the two over the other."""
    turns = {}
    for line in (json.loads(row) for path in paths for row in open(path)):
        turns.setdefault((line["cores"], line["circuit"]), {}).setdefault((line["run"], line["turn"]), {})[line["variant"]] = line["seconds"] if line["others"] <= 0.1 else None
    for cores in (1, 4):
        found = {}
        for circuit in MEET:
            good = [t for t in turns.get((cores, circuit), {}).values() if None not in t.values()]
            for variant in sorted({v for t in good for v in t} - {"", "copy"}):
                each = sorted(t[variant] / statistics.mean((t[""], t["copy"])) for t in good if variant in t)
                copy = statistics.median(t["copy"] / t[""] for t in good)
                low, _, high = statistics.quantiles(each, n=4)
                found.setdefault(variant, {})[circuit] = statistics.median(each)
                print(f"{cores} {circuit:20} {variant:10} {statistics.median(each):.3f} ({low:.3f} to {high:.3f}), the copy {copy:.3f}, {len(each)} turns of {statistics.median(t[''] for t in good):.3f} s")
        for variant, of in found.items():
            print(f"{cores} {variant}: mean {statistics.geometric_mean(of.values()):.4f} unfolded, {statistics.geometric_mean([r for c, r in of.items() if c not in FOLD]):.4f} as they come")


if __name__ == "__main__":
    {"kinds": lambda: kinds(sys.argv[2], sys.argv[3:]), "judge": lambda: judge(sys.argv[2]),
     "twelve": lambda: twelve(sys.argv[2], sys.argv[3:]), "ledger": lambda: ledger(sys.argv[2]),
     "clock": lambda: clock(int(sys.argv[2]), int(sys.argv[3]), sys.argv[4], sys.argv[5:]), "ratios": lambda: ratios(sys.argv[2:])}[sys.argv[1]]()
