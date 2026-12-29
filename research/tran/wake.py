#!/usr/bin/env python3
"""Settings of replay's rule: what each costs and what error it adds on the same grid, circuit by circuit.
    wake.py <folder> <driver of today> <driver of the trial> <into.tsv> <deck.txt>... -- <name>[=VARIABLE:value,...]...
The first setting is the one the others' instructions are held against. Error: as added.py, rms and worst over the limit, the larger of the two."""
import os
import sys

import numpy as np

sys.argv, given = [sys.argv[0], "1", "/dev/null", "/dev/null", "--"], sys.argv
source = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "judge.py")).read()
exec(source[: source.rindex("\nmain()")])
PERF = os.environ.get("PERF", "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf")
folder, today, trial, into = given[1:5]
split = given.index("--")
settings = [(s.partition("=")[0], dict(v.split(":") for v in s.partition("=")[2].split(",") if v)) for s in given[split + 1:]]
os.makedirs(folder, exist_ok=True)


def told(path, deck, name):
    """The careful run, the same grid solved to rounding, and the limit: made once and kept."""
    kept = f"{folder}/{name}.npz"
    if os.path.exists(kept):
        k = np.load(kept)
        return k["solved"], k["limit"], k["total"]
    open(path + ".16.txt", "w").write(re.sub(r"(?m)^tran (\S+)", lambda m: f"tran {float(m[1]) / 16!r}", open(deck).read()))
    fine = run(today, path + ".16.txt", path + ".16.out", 0.1, ["bypass=none", "published=updated"])[0]
    # Every tolerance but chgtol down by 1e4 and trtol up by as much leaves the rule of the step as it is.
    solved = run(today, deck, path + ".solved.out", 1e-4, ["bypass=none", "published=updated", "accuracy.trtol=7e4", "accuracy.chgtol=1e-14", "accuracy.itl4=60"])[0]
    point = run(today, deck, path + ".point.out", 1, ["bypass=none", "published=linearised"])[0]
    off = np.abs(point[:, 1:] - between(fine, corners(deck), point[:, 0]))
    total = np.array([np.sqrt(np.mean(off ** 2)), off.max()])
    own = np.abs(point[:, 1:] - solved[:, 1:]) if len(point) == len(solved) else np.zeros((1, 1))
    # A circuit whose watched nodes hardly move has no error to share out: a microvolt at least.
    limit = np.maximum(np.maximum(1e-6, 0.01 * total), [np.sqrt(np.mean(own ** 2)), own.max()])
    np.savez(kept, solved=solved, limit=limit, total=total)
    return solved, limit, total


def one(deck):
    name = os.path.basename(deck)[:-4].removesuffix(".tran")
    path = f"{folder}/{name}"
    try:
        solved, limit, total = told(path, deck, name)
    except SystemExit as why:
        return [[name, "-", "no reference", str(why)[-80:].replace("\n", " ")]]
    lines, base = [], None
    for setting, variables in settings:
        out = f"{path}.{setting}.out"
        done = subprocess.run([PERF, "stat", "-x", ",", "-e", "instructions:u", trial, deck, out, "workers=1", "repeats=1", "bypass=budget"], env=os.environ | variables | {"FOUR_COUNTS": "1"}, capture_output=True, text=True)
        text = open(out).read() if os.path.exists(out) else ""
        if "\nstatus complete" not in text:
            lines.append([name, setting, "not complete", done.stderr.strip()[-60:].replace("\n", " ")])
            continue
        os.remove(out)
        rows = np.array([[float(v) for v in line.split()[1:]] for line in text.split("\n") if line.startswith("row")])
        cost = next(float(l.split(",")[0]) for l in done.stderr.split("\n") if "instructions" in l) / 1e6
        base = base or cost
        counts = dict(re.findall(r"(\w+)=(\d+)", next(l for l in done.stderr.split("\n") if l.startswith("COUNTS"))))
        share = "grid moves"
        if len(rows) == len(solved) and np.abs(rows[:, 0] - solved[:, 0]).max() <= 1e-9 * solved[-1, 0]:
            off = np.abs(rows[:, 1:] - solved[:, 1:])
            share = f"{max(np.sqrt(np.mean(off ** 2)) / limit[0], off.max() / limit[1]):.4f}"
        lines.append([name, setting, f"{cost / base:.4f}", share, counts["evaluations"], counts["iterations"], counts["accepted"], f"{cost:.0f}", f"{1e3 * total[0]:.3f}"])
    return lines


with concurrent.futures.ThreadPoolExecutor(4) as pool, open(into, "a") as out:
    if out.tell() == 0:
        print("circuit", "setting", "instructions over the first", "added error over its limit", "evaluations", "iterations", "steps", "millions", "total error of ngspice's point, mV", sep="\t", file=out)
    for lines in pool.map(one, given[5:split]):
        for line in lines:
            print(*line, sep="\t", file=out, flush=True)
            print("  ".join(f"{x:>13}" for x in line), flush=True)
