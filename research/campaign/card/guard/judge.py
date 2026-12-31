#!/usr/bin/env python3
"""What the question by count costs and saves: lines 1 to 4 of KILL.md.

    python3 -I judge.py leaves <programs with the margin set aside> <turns> <deck>...     as chosen against evaluate=cpu
    python3 -I judge.py stays <programs> <turns> <deck>...                                as chosen against evaluate=cuda, which is never asked

Whole commands in turns, start-up in, each with its answers' hash. `card_under` in `src/session/advise/ask.zig` is the margin: a build with it at 1e9 takes the card for every deck that one
can run. Needs this machine's calibration with its card, in the $XDG_DATA_HOME of these runs."""
import hashlib, os, re, statistics, subprocess, sys, tempfile, time


def ran(folder, deck, words):
    log = os.path.join(os.environ["XDG_DATA_HOME"], "circuit-core", "runs.log")
    if os.path.exists(log):
        os.remove(log)
    time.sleep(1.5)  # or the driver's monitor still shows the run before, and the choice sees a card in use
    net = deck.endswith(".cir")
    program = [os.path.join(folder, "circuit-spice"), deck] if net else [os.path.join(folder, "circuit-core"), "run", deck]
    if "evaluate=cuda" in words and not net:
        words = [*words, "linear=held_factor"]
    with tempfile.TemporaryDirectory(dir="/dev/shm") as room:
        began = time.perf_counter()
        done = subprocess.run([*program, *words, "out=" + os.path.join(room, "o")], capture_output=True, text=True, errors="replace")
        took = time.perf_counter() - began
        rows = hashlib.sha256(open(os.path.join(room, "o"), "rb").read()).hexdigest()[:10] if os.path.exists(os.path.join(room, "o")) else "none"
    said = " ".join((done.stdout + " " + done.stderr).split())
    left = re.search(r"card stopped at (\S+) s of the run: (.*?);", said)
    return took, rows, (left[1] if left else ""), "using the" in said or done.returncode != 0


def main():
    what, folder, turns, *decks = sys.argv[1:]
    other = "evaluate=cpu" if what == "leaves" else "evaluate=cuda"
    for deck in decks:
        chosen, against = [], []
        for turn in range(int(turns)):
            for side, words in ((chosen, []), (against, [other]))[:: 1 if turn % 2 == 0 else -1]:
                side.append(ran(folder, deck, words))
        mine, theirs = (statistics.median(run[0] for run in side) for side in (chosen, against))
        rows = {run[1] for run in chosen}
        same = "same bytes twice" if len(rows) == 1 and len(chosen) > 1 else "ONE RUN" if len(chosen) == 1 else "OTHER BYTES"
        print(f"{os.path.basename(deck):32} {mine:8.2f} s, {other} {theirs:8.2f}: {mine / theirs:.3f}, {mine - theirs:+.2f} s; {'left at ' + chosen[0][2] + ' s' if chosen[0][2] else 'stayed'}; {same}"
              f"{', those of ' + other if rows == {against[0][1]} else ''}{'; CARD IN USE OR REFUSED' if any(run[3] for run in chosen + against) else ''}", flush=True)


main()
