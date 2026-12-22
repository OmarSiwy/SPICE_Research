#!/usr/bin/env python3
"""The window's kill line on real cores: the loop that solves one step at a
time against a window of steps, in one binary, on one team size.

Usage (standard library only; from this directory):
    python3 kill_line.py decks <directory>                 write the decks (needs this repository, not ngspice)
    python3 kill_line.py run <driver> <directory> [workers=16] [window=16] [turns=5] [<case>...]

Build the driver in ../vs-ngspice (models inline, no probe; `-Dcpu` only
when it is built on another machine than it runs on):
    python3 -m ziglang build --cache-dir ../../.zig-cache -Drelease --prefix zig-out/release

A turn runs, in processes of their own and in an order that reverses every
turn: the loop on one worker, on 4, on 8 and on `workers`, and the window on
`workers`. A process solves twice and its second run counts, the first being
cold. The least and the median over the turns are printed, and the gain
over the loop on the same team and over the loop at its best worker count.

The answers are checked before a time is: every run completes; the loop's
bytes are one worker's at every worker count; the window's bytes are those of
the same window on one worker (run once, not timed); the window's counts are
those of `counts.tsv`, where the case is listed, within 2%; and the watched
nodes' largest distance from the loop's points is printed (two grids: some
tens of millivolts on an edge is a fraction of a picosecond; the judge of
accuracy is `../vs-ngspice/reference.py`). Exit 0 when the line is met, 1
when it is not, 2 when an answer is wrong.
"""
import hashlib
import os
import statistics
import subprocess
import sys

SMALL = ["ring_100", "logic_100", "sram_100", "sampler_100", "ring_1k", "logic_1k", "sram_1k", "sampler_1k"]
LARGE = ["tran_chain_10k", "logic_10k"]
GAIN, CASES_NEEDED = 1.5, 4  # the kill line, over the loop on the same team, on the eight small cases
WATCHED = 24
HERE = os.path.dirname(os.path.abspath(__file__))


def write_decks(directory):
    """Every case as the driver reads it, watching nodes spread over the declared order."""
    sys.dont_write_bytecode = True
    sys.path.insert(0, os.path.join(HERE, "..", "vs-ngspice"))
    import compare
    os.makedirs(directory, exist_ok=True)
    for name in SMALL + LARGE:
        description = compare.CASES[name]()
        nodes = list(description.nodes)
        count = min(WATCHED, len(nodes))
        description.watch = [nodes[k * len(nodes) // count] for k in range(count)]
        with open(os.path.join(directory, name + ".txt"), "w") as out:
            out.write(description.core_text())


def solve(driver, deck, workers, window):
    """One process: its last run's seconds, its counts, its rows and their digest."""
    answers = f"{deck}.{os.getpid()}.out"
    subprocess.run([driver, deck, answers, f"workers={workers}", "repeats=2", f"window={window}"], check=True, capture_output=True)
    seconds, counts, rows, status = None, {}, [], None
    with open(answers) as text:
        for line in text:
            fields = line.split()
            if not fields:
                continue
            if fields[0] == "run_ns":
                seconds = int(fields[-1]) / 1e9
            elif fields[0] == "status":
                status = fields[1]
            elif fields[0] == "steps":
                counts = {key: int(value) for key, value in zip(fields[1::2], fields[2::2])}
            elif fields[0] == "row":
                rows.append(line)
    os.remove(answers)
    if status != "complete":
        raise SystemExit(f"{deck} workers={workers} window={window}: {status}")
    return seconds, counts, rows, hashlib.sha256("".join(rows).encode()).hexdigest()


def distance(rows, against):
    """The largest distance in volts of `rows` from the line through `against`'s points."""
    table = [[float(value) for value in row.split()[1:]] for row in against]
    worst, at = 0.0, 1
    for row in rows:
        values = [float(value) for value in row.split()[1:]]
        while at + 1 < len(table) and table[at][0] < values[0]:
            at += 1
        low, high = table[at - 1], table[at]
        theta = (values[0] - low[0]) / (high[0] - low[0])
        worst = max(worst, max(abs(v - a - theta * (b - a)) for v, a, b in zip(values[1:], low[1:], high[1:])))
    return worst


def expected(window):
    """Counts of the window on the machine it was written on, by case."""
    table = {}
    with open(os.path.join(HERE, "counts.tsv")) as text:
        names = next(text).split()
        for line in text:
            row = dict(zip(names, line.split()))
            if int(row["window"]) == window:
                table[row["case"]] = {key: int(row[key]) for key in ("accepted", "rejected", "iterations", "rounds")}
    return table


def judge_case(driver, directory, case, workers, window, turns, wanted):
    """Runs and prints one case; returns its gain over the loop on the same team."""
    deck = os.path.join(directory, case + ".txt")
    teams = sorted({1, 4, 8, workers})
    kinds = [(team, 1) for team in teams if team <= workers] + [(workers, window)]
    _, alone_counts, _, alone = solve(driver, deck, 1, window)
    times, last = {kind: [] for kind in kinds}, {}
    for turn in range(turns):
        for kind in kinds if turn % 2 == 0 else reversed(kinds):
            seconds, counts, rows, digest = solve(driver, deck, *kind)
            times[kind].append(seconds)
            if last.setdefault(kind, (counts, rows, digest))[2] != digest:
                raise SystemExit(f"{case}: {kind} differs between two runs")
    for kind in kinds[:-1]:
        if last[kind][2] != last[(1, 1)][2]:
            raise SystemExit(f"{case}: the loop on {kind[0]} workers is not the loop on one")
    windowed = last[(workers, window)]
    if windowed[2] != alone or windowed[0] != alone_counts:
        raise SystemExit(f"{case}: the window on {workers} workers is not the window on one")
    for key, value in wanted.get(case, {}).items():
        if abs(windowed[0][key] - value) > max(2, 0.02 * value):
            raise SystemExit(f"{case}: {key} is {windowed[0][key]}, expected {value}")
    middle = {kind: statistics.median(values) for kind, values in times.items()}
    best = min(kinds[:-1], key=middle.get)
    same, over_best = middle[(workers, 1)] / middle[kinds[-1]], middle[best] / middle[kinds[-1]]
    loops = "; ".join(f"{team}: {min(times[(team, 1)]) * 1e3:.1f}, {middle[(team, 1)] * 1e3:.1f}" for team, _ in kinds[:-1])
    print(f"{case} | loop by workers, ms (least, median) {loops} | window {window} on {workers}: {min(times[kinds[-1]]) * 1e3:.1f}, {middle[kinds[-1]] * 1e3:.1f}"
          f" | gain {same:.2f} on the same team, {over_best:.2f} over the loop at its best ({best[0]})"
          f" | iterations {last[(1, 1)][0]['iterations']}, rounds {windowed[0]['rounds']}, evaluations {windowed[0]['iterations']}"
          f" | {distance(windowed[1], last[(1, 1)][1]) * 1e3:.1f} mV from the loop", flush=True)
    return same


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "decks":
        write_decks(sys.argv[2])
        return 0
    if len(sys.argv) < 4 or sys.argv[1] != "run":
        sys.stderr.write(__doc__)
        return 2
    settings = {"workers": 16, "window": 16, "turns": 5}
    cases = []
    for argument in sys.argv[4:]:
        key, given, value = argument.partition("=")
        if given:
            settings[key] = int(value)
        else:
            cases.append(argument)
    wanted = expected(settings["window"])
    gains = {}
    try:
        for case in cases or SMALL + LARGE:
            gains[case] = judge_case(sys.argv[2], sys.argv[3], case, settings["workers"], settings["window"], settings["turns"], wanted)
    except SystemExit as wrong:
        print(f"WRONG ANSWER: {wrong}")
        return 2
    passed = [case for case in SMALL if gains.get(case, 0) >= GAIN]
    met = len(passed) >= CASES_NEEDED
    print(f"kill line ({GAIN}x over the loop on the same team on {CASES_NEEDED} of the 8): {'met' if met else 'not met'}, {len(passed)}: {' '.join(passed)}")
    return 0 if met else 1


if __name__ == "__main__":
    sys.exit(main())
