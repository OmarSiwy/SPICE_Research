#!/usr/bin/env python3
"""The window's kill line on real cores: the loop that solves one step at a
time against a window of steps, in one binary, on one team size, with
ngspice beside them.

Usage (standard library only; from this directory):
    python3 kill_line.py decks <directory>                 write the decks (needs this repository, not ngspice)
    python3 kill_line.py run <driver> <directory> [teams=16,32] [turns=5] [ngspice=<binary>] [<case>...]

Build the driver in ../vs-ngspice on the machine that runs it (models
inline, no probe), and ngspice 45.2 with `--enable-klu --enable-openmp`:
    python3 -m ziglang build --cache-dir ../../.zig-cache -Drelease --prefix zig-out/release
`real_cores.sh` does all of it on a bare machine, one thread a real core.

A turn runs, in processes of their own and in an order that reverses every
turn: the loop on 1, 4 and 8 workers and on each team, a window as wide as
each team on that team, and ngspice on one thread and on each team. The cases
of 10,000 transistors take two turns, their loops on 1 and 4 workers one. A
process of the core solves twice and its second run counts, the first being
cold; against ngspice, whose "Total analysis time" is one cold analysis, the
core's circuit build and first run count. Medians are printed.

The answers are checked before a time is: every run completes; the loop's
bytes are one worker's at every worker count; a window's bytes are those of
the same window on one worker (run once, not timed); a window accepts as
many steps as the loop. The watched nodes' largest distance from the loop's
points is printed; the judge of accuracy is `../vs-ngspice/truth.py`. Exit 0
when the line is met, 1 when it is not, 2 when an answer is wrong.
"""
import hashlib
import os
import re
import statistics
import subprocess
import sys
import tempfile

SMALL = ["ring_100", "logic_100", "sram_100", "sampler_100", "ring_1k", "logic_1k", "sram_1k", "sampler_1k"]
LARGE = ["tran_chain_10k", "logic_10k", "sram_10k", "ring_10k"]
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
        for suffix, text in ((".txt", description.core_text()), (".cir", description.ngspice_deck("answers"))):
            with open(os.path.join(directory, name + suffix), "w") as out:
                out.write(text)


def solve(driver, deck, workers, window, repeats=2):
    """One process: the seconds of its build and first run and of its last
    run, its counts, its rows and their digest."""
    answers = f"{deck}.{os.getpid()}.out"
    subprocess.run([driver, deck, answers, f"workers={workers}", f"repeats={repeats}", f"window={window}"], check=True, capture_output=True)
    build, first, seconds, counts, rows, status = 0.0, None, None, {}, [], None
    with open(answers) as text:
        for line in text:
            fields = line.split()
            if not fields:
                continue
            if fields[0] == "build_ns":
                build = int(fields[1]) / 1e9
            elif fields[0] == "run_ns":
                first, seconds = int(fields[1]) / 1e9, int(fields[-1]) / 1e9
            elif fields[0] == "status":
                status = fields[1]
            elif fields[0] == "steps":
                counts = {key: int(value) for key, value in zip(fields[1::2], fields[2::2])}
            elif fields[0] == "row":
                rows.append(line)
    os.remove(answers)
    if status != "complete":
        raise SystemExit(f"{deck} workers={workers} window={window}: {status}")
    return build + first, seconds, counts, rows, hashlib.sha256("".join(rows).encode()).hexdigest()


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


def ngspice_seconds(binary, deck, threads):
    """One ngspice process: its "Total analysis time" with `threads` OpenMP threads."""
    with tempfile.TemporaryDirectory() as work:
        with open(os.path.join(work, ".spiceinit"), "w") as out:
            out.write(f"set num_threads={threads}\n")
        done = subprocess.run([binary, "-b", os.path.abspath(deck)], cwd=work, capture_output=True, text=True,
                              env=os.environ | {"OMP_NUM_THREADS": str(threads), "HOME": work})
    found = re.search(r"^Total analysis time \(seconds\) = ([-+0-9.eE]+)", done.stdout, re.M)
    if done.returncode != 0 or found is None:
        raise SystemExit(f"ngspice failed on {deck}: {done.stdout[-600:]} {done.stderr[-600:]}")
    return float(found.group(1))


def judge_case(driver, directory, case, teams, turns, ngspice):
    """Runs and prints one case; returns its gain over the loop on each team."""
    deck = os.path.join(directory, case + ".txt")
    few = [workers for workers in (1, 4, 8) if workers < teams[0]]
    kinds = [("loop", workers) for workers in few + teams] + [("window", team) for team in teams]
    if ngspice:
        kinds += [("ngspice", threads) for threads in [1] + teams]
    if case in LARGE:
        turns = min(turns, 2)
    times, cold, last = {kind: [] for kind in kinds}, {kind: [] for kind in kinds}, {}
    for turn in range(turns):
        for kind in kinds if turn % 2 == 0 else reversed(kinds):
            name, workers = kind
            if case in LARGE and turn > 0 and name == "loop" and workers < 8:
                continue
            if name == "ngspice":
                times[kind].append(ngspice_seconds(ngspice, deck[:-4] + ".cir", workers))
                continue
            first, seconds, counts, rows, digest = solve(driver, deck, workers, workers if name == "window" else 1)
            times[kind].append(seconds)
            cold[kind].append(first)
            if last.setdefault(kind, (counts, rows, digest))[2] != digest:
                raise SystemExit(f"{case}: {kind} differs between two runs")
    loop = last[("loop", teams[0])]
    for kind, (counts, _, digest) in last.items():
        if kind[0] == "loop" and digest != loop[2]:
            raise SystemExit(f"{case}: the loop on {kind[1]} workers is not the loop on {teams[0]}")
        if kind[0] == "window":
            _, _, alone, _, one = solve(driver, deck, 1, kind[1], repeats=1)
            if one != digest or alone != counts:
                raise SystemExit(f"{case}: the window of {kind[1]} on as many workers is not the window on one")
            if counts["accepted"] != loop[0]["accepted"]:
                raise SystemExit(f"{case}: the window of {kind[1]} accepts {counts['accepted']} steps, the loop {loop[0]['accepted']}")
    middle = {kind: statistics.median(values) for kind, values in times.items()}
    milliseconds = lambda name: ", ".join(f"{workers}: {middle[(name, workers)] * 1e3:.1f}" for kind, workers in kinds if kind == name)
    print(f"{case} | loop ms {milliseconds('loop')} | window ms {milliseconds('window')}" + (f" | ngspice ms {milliseconds('ngspice')}" if ngspice else ""), flush=True)
    gains = {}
    best = min(middle[kind] for kind in kinds if kind[0] == "loop")
    fastest = min((middle[kind] for kind in kinds if kind[0] == "ngspice"), default=None)
    for team in teams:
        window = ("window", team)
        gains[team] = middle[("loop", team)] / middle[window]
        counts, rows, _ = last[window]
        spread = f"{min(times[window]) * 1e3:.1f} to {max(times[window]) * 1e3:.1f}"
        text = (f"  window {team}: gain {gains[team]:.2f} on its team, {best / middle[window]:.2f} over the loop at its best; {spread} ms; "
                f"iterations {loop[0]['iterations']}, rounds {counts['rounds']}, evaluations {counts['iterations']}, "
                f"steps {counts['accepted']}, {counts['rejected']} against {loop[0]['rejected']} rejected; {distance(rows, loop[1]) * 1e3:.2f} mV from the loop")
        if ngspice:
            first = statistics.median(cold[window])
            text += (f"; cold {first * 1e3:.1f} ms, {middle[('ngspice', 1)] / first:.1f}x ngspice on one thread, "
                     f"{middle[('ngspice', team)] / first:.1f}x on {team}, {fastest / first:.1f}x at its best")
        print(text, flush=True)
    return gains


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "decks":
        write_decks(sys.argv[2])
        return 0
    if len(sys.argv) < 4 or sys.argv[1] != "run":
        sys.stderr.write(__doc__)
        return 2
    teams, turns, ngspice, cases = [16], 5, None, []
    for argument in sys.argv[4:]:
        key, given, value = argument.partition("=")
        if not given:
            cases.append(argument)
        elif key == "teams":
            teams = sorted(int(team) for team in value.split(","))
        elif key == "turns":
            turns = int(value)
        elif key == "ngspice":
            ngspice = value
        else:
            sys.stderr.write(__doc__)
            return 2
    gains = {}
    wrong = False
    for case in cases or SMALL + LARGE:
        try:
            gains[case] = judge_case(os.path.abspath(sys.argv[2]), sys.argv[3], case, teams, turns, ngspice)
        except SystemExit as fault:
            print(f"WRONG ANSWER: {fault}", flush=True)
            wrong = True
    for team in teams:
        passed = [case for case in SMALL if gains.get(case, {}).get(team, 0) >= GAIN]
        verdict = "met" if len(passed) >= CASES_NEEDED else "not met"
        print(f"kill line at {team} ({GAIN}x over the loop on the same team on {CASES_NEEDED} of the 8): {verdict}, {len(passed)}: {' '.join(passed)}", flush=True)
    if wrong:
        return 2
    return 0 if sum(gains.get(case, {}).get(teams[0], 0) >= GAIN for case in SMALL) >= CASES_NEEDED else 1


if __name__ == "__main__":
    sys.exit(main())
