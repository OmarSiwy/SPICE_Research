#!/usr/bin/env python3
"""The choice of card or processor against both sides run: lines 1 and 2 of KILL.md.

    python3 -I judge.py run <folder with circuit-spice and circuit-core> <list> <out.tsv> [turns=3] [only=name,...]
    python3 -I judge.py table <out.tsv>

A line of the list is a name and a deck: `.cir` for circuit-spice, `.txt` for circuit-core run. Each turn runs the program as it comes, then with
`evaluate=cuda`, then with `evaluate=cpu`, whole commands, start-up in, the order turned by one each time. The program needs this machine's
calibration with its card, in the $XDG_DATA_HOME of these runs: the log of runs beside it is removed before each."""
import os, re, statistics, subprocess, sys, tempfile, time

ARMS = {"chosen": [], "card": ["evaluate=cuda"], "host": ["evaluate=cpu"]}
UNITS = {"us": 1e-6, "ms": 1e-3, "s": 1, "min": 60, "h": 3600, "days": 86400}
SPAN = re.compile(r"([\d.]+) (us|ms|s|min|h|days) (?:to|and) ([\d.]+) (us|ms|s|min|h|days)")


def ran(folder, deck, arm):
    program = [os.path.join(folder, "circuit-spice"), deck] if deck.endswith(".cir") else [os.path.join(folder, "circuit-core"), "run", deck]
    words = ARMS[arm] + (["linear=held_factor"] if arm == "card" and not deck.endswith(".cir") else [])
    # What an earlier turn left in the log would tell this one its answer.
    log = os.path.join(os.environ["XDG_DATA_HOME"], "circuit-core", "runs.log")
    if os.path.exists(log):
        os.remove(log)
    time.sleep(1.5)  # or the driver's monitor still shows the run before, and the choice sees a card in use
    with tempfile.TemporaryDirectory(dir="/dev/shm") as room:
        began = time.perf_counter()
        done = subprocess.run([*program, *words, "out=" + os.path.join(room, "o")], capture_output=True, text=True, errors="replace", cwd=os.path.dirname(deck))
        took = time.perf_counter() - began
    said = " ".join((done.stdout + " " + done.stderr).split())
    refused = done.returncode != 0 or "refused:" in said or "the processor ran this" in said or "The processor ran it" in said
    span = SPAN.search(said)
    told = [float(span[1]) * UNITS[span[2]], float(span[3]) * UNITS[span[4]]] if span else [0, 0]
    # `circuit-core` has its pick on the line "Runs ..." and the runner-up on "Next: ...": the pick alone counts. `circuit-spice` begins with "on the <card>, ".
    picked = [line for line in (done.stdout + "\n" + done.stderr).splitlines() if line.startswith("Runs ") or re.match(r"on the [^,;]+, [\d.]+ \w+ to ", line)]
    side = "card" if picked and (picked[0].startswith("on the ") or "the card (" in picked[0]) else "host"
    return took, refused, side, told


def run(folder, listed, out, turns, only):
    decks = [line.split()[:2] for line in open(listed) if line.strip() and not line.startswith("#")]
    arms = list(ARMS)
    with open(out, "a") as log:
        for name, deck in decks:
            if only and name not in only:
                continue
            for turn in range(turns):
                for arm in arms[turn % 3:] + arms[:turn % 3]:
                    took, refused, side, told = ran(os.path.abspath(folder), os.path.abspath(deck), arm)
                    print(name, turn, arm, f"{took:.4f}", "refused" if refused else "ran", side if arm == "chosen" else arm, *(f"{t:.4g}" for t in told), sep="\t", file=log, flush=True)


def table(path):
    rows = {}
    for line in open(path):
        name, _, arm, took, status, side, low, high = line.rstrip("\n").split("\t")
        rows.setdefault(name, {}).setdefault(arm, []).append((float(took), status, side, float(low), float(high)))
    right = both = inside = told = hosts = 0
    ratios, worst = [], 0
    for name, arms in rows.items():
        if any(status != "ran" for arm in arms.values() for _, status, *_ in arm):
            print(f"{name:>24}  one side did not run it")
            continue
        card, host, chosen = (statistics.median(row[0] for row in arms[arm]) for arm in ("card", "host", "chosen"))
        side = arms["chosen"][0][2]
        mine, other = (card, host) if side == "card" else (host, card)
        both += 1
        right += mine <= other
        hosts += host <= card
        worst = max(worst, mine / other)
        low, high = arms["chosen"][0][3:]
        words = ""
        if high:
            middle = (low * high) ** 0.5
            told += 1
            inside += low <= chosen <= high
            ratios.append(max(chosen / middle, middle / chosen))
            words = f"told {low:.3g} to {high:.3g}, {chosen / middle:.2f} of its middle"
        print(f"{name:>24}  card {card:8.3f}  host {host:8.3f}  took the {side}, {chosen:8.3f} s {'' if mine <= other else f'WRONG by {mine / other:.2f}'}  {words}")
    print(f"\n{right} of {both} right (9 in 10 asked), the dearest wrong one {worst:.2f} (1.2 allowed); always the processor: {hosts} right; of {told} told {inside} inside (8 in 10), "
          f"{statistics.median(ratios) if ratios else float('nan'):.2f} off on the median (1.5)")


if __name__ == "__main__":
    what, *words = sys.argv[1:]
    given = dict(word.split("=", 1) for word in words if "=" in word)
    plain = [word for word in words if "=" not in word]
    if what == "table":
        table(plain[0])
    else:
        run(*plain, int(given.get("turns", 3)), given["only"].split(",") if "only" in given else None)
