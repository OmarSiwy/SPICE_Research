#!/usr/bin/env python3
"""The coverage table's timings to their end, in pieces of under five minutes that give way to others.

Usage: RESULTS=<new folder> DRIVER=<vs-driver, its commit beside it in vs-driver.commit> python3 -I research/coverage/pieces.py <timed.sh> [<circuit>...]

Each piece is `run.py time` inside `timed.sh`, which gives it four cores with a cache of their own and says at the end whether anybody
disturbed it; only then its rows are kept. Between two pieces the cores are free for whoever waits. A piece starts only while programs
that work outside the folders of this project (WE) take less than half a core together, looked at for ten seconds. Stop it at any time:
the next start goes on after the last kept piece. A file `stop` in $RESULTS ends it after the piece at hand.
"""
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
WE = ("/home/omare/Documents/Projects/Ongoing/SPICE_Research", "/home/omare/Documents/Projects/Ongoing/spice-work", "/home/claude", "/tmp", "/dev/shm", "/nix", "/proc")
PROJECTS = "/home/omare/Documents/Projects"  # of what is not ours, only what works in a project counts: the desktop never rests


def taken():
    """Seconds of processor time so far, by process, of the programs of other projects."""
    spent = {}
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            where = os.readlink(f"/proc/{pid}/cwd")
            if where.startswith(PROJECTS) and not where.startswith(WE):
                fields = open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split()
                spent[pid] = sum(map(int, fields[11:15])) / os.sysconf("SC_CLK_TCK")
        except OSError:  # it has ended, or is not ours to look at
            continue
    return spent


def others(seconds=10):
    """The cores that other projects take, over `seconds`."""
    before = taken()
    time.sleep(seconds)
    return sum(now - before.get(pid, now) for pid, now in taken().items()) / seconds


def main():
    if len(sys.argv) < 2 or "RESULTS" not in os.environ or "DRIVER" not in os.environ:
        raise SystemExit(__doc__)
    results = os.environ["RESULTS"]
    os.makedirs(results, exist_ok=True)
    kept = void = 0
    while not os.path.exists(os.path.join(results, "stop")):
        while others() > 0.5:
            time.sleep(50)
        began = time.time()
        told = subprocess.run([sys.argv[1], sys.executable, "-I", os.path.join(HERE, "run.py"), "time", *sys.argv[2:]], capture_output=True, text=True)
        lines, pending = told.stdout.strip().split("\n"), os.path.join(results, "pending")
        if told.returncode or len(lines) < 2:
            raise SystemExit(told.stdout + told.stderr)
        alone = lines[-1].startswith("ALONE")
        kept, void = kept + alone, 0 if alone else void + 1
        if alone:
            for file in os.listdir(pending):
                os.replace(os.path.join(pending, file), os.path.join(results, file))
        print(f"{time.strftime('%H:%M')} piece {kept}, {time.time() - began:.0f} s: {lines[-1]}; {len(lines) - 2} ways, the last {lines[-3] if len(lines) > 2 else 'none'}", flush=True)
        if alone and lines[-2] == "all done":
            print("all done", flush=True)
            return
        if void > 3:
            time.sleep(600)


if __name__ == "__main__":
    main()
