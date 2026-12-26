#!/usr/bin/env python3
"""Every netlist with a transient on two programs: which end otherwise, and which move a byte.
OURS=<circuit-spice> BEFORE=<circuit-spice of main> [JOBS=4] netlists.py [folder or file]...     467 netlists of the repository's own in 40 s; 265 more with the conformance suite's tests/netlist
The decks are those beside this file (`decks`, `pulses`, `faults.txt`), of research/events/decks and research/stranger/switches/decks, the circuits that `long_runs.py` makes, and what is named. Each runs on one worker, 60 s and 3 GB at most.
Exit 1: a deck that both end has other bytes, or one ends that did not, or the other way round. A cleanup exits 0; a change of the steps names what is printed here, each with its judge.
26 December 2026: it held short-edge, 535 netlists that both programs end and no byte moved, and found that 40 which ended anew were another branch's."""
import collections, glob, hashlib, os, re, resource, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
import long_runs
P = {who: os.path.abspath(os.environ[who]) for who in ("OURS", "BEFORE")}
HERE = os.path.dirname(os.path.abspath(__file__)); TOP = os.path.join(HERE, "../../..")


def decks(named):
    """name -> (text, the folder its `.include` starts from)"""
    found = {}; files = []
    for place in (HERE, os.path.join(TOP, "research/events/decks"), os.path.join(TOP, "research/stranger/switches/decks"), *named):
        files += [place] if os.path.isfile(place) else sorted(f for end in ("txt", "cir", "sp") for f in glob.glob(os.path.join(place, "**/*." + end), recursive=True))
    for file in dict.fromkeys(map(os.path.abspath, files)):
        text = open(file, errors="ignore").read(); name = os.path.relpath(file, TOP if file.startswith(os.path.abspath(TOP)) else os.path.commonpath([file, *map(os.path.abspath, named)]))
        parts = re.split(r"(?m)^=== ?(.*)$", text)[1:] if file.endswith(".txt") else ["", text]
        for title, body in zip(parts[::2], parts[1::2]):
            if re.search(r"(?im)^\s*\.?tran\b", body): found[(name + " " + title).strip()] = (title + body if title else body, os.path.dirname(file))
    return found | {"long_runs.py " + name: (f"{name}\n{c.cards}.tran {c.line}\n.end\n", HERE) for name, c in long_runs.circuits()}


def run(who, text, folder):
    """how it ended, what it said of its points, the sum of all it wrote"""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as f:
        for name in os.listdir(folder): os.symlink(os.path.join(folder, name), os.path.join(f, name))
        deck = os.path.join(f, "this-deck.cir"); open(deck, "w").write(text)
        try: r = subprocess.run([P[who], deck, "out=" + f + "/o.csv", "threads=1"], cwd=f, capture_output=True, text=True, errors="ignore", timeout=60, preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_DATA, (3 << 30, 3 << 30)))
        except subprocess.TimeoutExpired: return "over 60 s", "", ""
        said = re.findall(r"Transient Analysis[^:]*: (.*)", r.stdout); total = hashlib.sha256()
        for x in sorted(glob.glob(f + "/o.csv*")): total.update(open(x, "rb").read())
        return "gives up" if any("NOT COMPLETE" in x for x in said) else "ends" if said and r.returncode == 0 else "no run", "; ".join(said)[:70], total.hexdigest()


if __name__ == "__main__":
    every = decks(sys.argv[1:]); jobs = [(name, who) for name in every for who in ("BEFORE", "OURS")]
    with ThreadPoolExecutor(int(os.environ.get("JOBS", 4))) as pool: got = dict(zip(jobs, pool.map(lambda job: run(job[1], *every[job[0]]), jobs)))
    faults = 0
    for name in every:
        before, ours = got[name, "BEFORE"], got[name, "OURS"]
        if before[0] != ours[0]: faults += 1; print(f"{name}: {before[0]} ({before[1]}) -> {ours[0]} ({ours[1]})")
        elif before[0] == "ends" and before[2] != ours[2]: faults += 1; print(f"{name}: other bytes, {before[1]} -> {ours[1]}")
    print(len(every), "netlists;", ", ".join(f"{n} {a} -> {b}" for (a, b), n in collections.Counter((got[name, "BEFORE"][0], got[name, "OURS"][0]) for name in every).most_common())); print(faults, "faults"); sys.exit(faults > 0)
