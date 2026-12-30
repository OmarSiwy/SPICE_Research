#!/usr/bin/env python3
"""What the command tells a user beforehand against what the run then took: told.py <final.jsonl> [more decks]...
Every deck of the final measurement is started as typed (no `threads=`), its telling read off the terminal and the run stopped there; the time it took is the
median of its `typed` runs in final.jsonl, by the same program on the same machine. A deck beyond those is run to its end here.
Prints a line a deck that was told, and at the end: how many of the times lie inside the range told, how far the middle (the root of its ends' product) is off,
and which runs of over two seconds were told nothing."""
import json, math, os, re, statistics, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "final"))
taken, more = sys.argv[1], sys.argv[2:]
sys.argv = ["final.py"]
import final  # noqa: E402
UNIT = {"us": 1e-6, "ms": 1e-3, "s": 1, "min": 60, "h": 3600, "minutes": 60, "minute": 60, "hours": 3600, "hour": 3600, "seconds": 1, "second": 1, "days": 86400, "day": 86400}
NUMBER = r"([\d.]+) ?(us|ms|s|min(?:utes?)?|h(?:ours?)?|seconds?|days?)\b"


def told(text, folder, wait):
    """The range in seconds that the command tells of the deck `text`, None for nothing; and the run's own time where it ended within `wait`."""
    open(folder + "/deck.cir", "w").write(text)
    began = time.perf_counter()
    run = subprocess.Popen([final.FINAL + "/bin/circuit-spice", "deck.cir", "out=o.raw", "format=raw"], cwd=folder, stdout=open(folder + "/said", "w"), stderr=subprocess.DEVNULL, env={"HOME": folder, "XDG_DATA_HOME": folder, "PATH": "/usr/bin"})
    while run.poll() is None and time.perf_counter() - began < wait:
        time.sleep(0.02)
        found = re.search(rf"between {NUMBER} and {NUMBER}", open(folder + "/said").read())
        if found and wait < 1e4:
            break
    took = time.perf_counter() - began if run.poll() is not None else None
    run.kill(), run.wait()
    said = open(folder + "/said").read()
    found = re.search(rf"between {NUMBER} and {NUMBER}", said)
    return (float(found[1]) * UNIT[found[2]], float(found[3]) * UNIT[found[4]]) if found else None, took


runs = {}
for line in open(taken):
    r = json.loads(line)
    if r.get("way") == "typed" and r.get("seconds") and not r.get("over"):
        runs.setdefault(r["row"], []).append(r["seconds"])
rows, silent = [], []
with tempfile.TemporaryDirectory(dir="/dev/shm", prefix="told.") as folder:
    for row, walls in sorted(runs.items(), key=lambda kv: statistics.median(kv[1])):
        deck = final.ROWS[row][1] if row in final.ROWS else final.deck_path(row)
        took = statistics.median(walls)
        try:
            text = final.deck_of(final.beside(deck))
        except Exception as error:  # noqa: BLE001
            print(row, "not read:", error)
            continue
        said, _ = told(text, folder, max(8.0, 0.8 * took) if took < 60 else 40.0)
        (rows if said else silent).append((row, took, said))
    for path in more:
        said, took = told(open(path).read(), folder, 1e5)
        (rows if said else silent).append((os.path.basename(path), took, said))
for row, took, (low, high) in rows:
    print(f"{row:34} took {took:8.2f} s, told {low:.3g} to {high:.3g} s, middle {math.sqrt(low * high) / took:5.2f} of it{'' if low <= took <= high else '  OUTSIDE'}")
if rows:
    off = [max(m, 1 / m) for m in (math.sqrt(low * high) / took for _, took, (low, high) in rows)]
    print(f"{sum(low <= took <= high for _, took, (low, high) in rows)} of {len(rows)} inside the range; the middle is off {statistics.median(off):.2f} times on the median, {max(off):.1f} at most")
print("over two seconds and told nothing:", ", ".join(f"{row} {took:.1f} s" for row, took, _ in silent if took > 2) or "none")
