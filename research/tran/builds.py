#!/usr/bin/env python3
"""Whole builds of replay's rule against today's, circuit by circuit: what each costs and what error it adds on the same grid (KILL.md, 9).
    builds.py <folder> <into.tsv> <deck.txt>... -- today=<driver> <name>=<driver>...
Error: as added.py, rms and worst over the limit, the larger of the two, and both in uV; the careful runs are today's driver's, kept in <folder>. Decks already in <into.tsv> are passed over. $AT_ONCE decks at a time."""
import os
import sys

import numpy as np

sys.argv, given = [sys.argv[0], "1", "/dev/null", "/dev/null", "--"], sys.argv
source = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "judge.py")).read()
exec(source[: source.rindex("\nmain()")])
PERF = os.environ.get("PERF", "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf")
folder, into = given[1:3]
split = given.index("--")
builds = [word.split("=", 1) for word in given[split + 1:]]
today = builds[0][1]
os.makedirs(folder, exist_ok=True)


def told(path, deck):
    """The same grid solved to rounding, and the limit: made once and kept."""
    if os.path.exists(path + ".npz"):
        k = np.load(path + ".npz")
        return k["solved"], k["limit"], k["total"]
    open(path + ".16.txt", "w").write(re.sub(r"(?m)^tran (\S+)", lambda m: f"tran {float(m[1]) / 16!r}", open(deck).read()))
    fine = run(today, path + ".16.txt", path + ".16.out", 0.1, ["bypass=none", "published=updated"])[0]
    os.remove(path + ".16.txt")
    # Every tolerance but chgtol down by 1e4 and trtol up by as much leaves the rule of the step as it is.
    solved = run(today, deck, path + ".solved.out", 1e-4, ["bypass=none", "published=updated", "accuracy.trtol=7e4", "accuracy.chgtol=1e-14", "accuracy.itl4=60"])[0]
    point = run(today, deck, path + ".point.out", 1, ["bypass=none", "published=linearised"])[0]
    off = np.abs(point[:, 1:] - between(fine, corners(deck), point[:, 0]))
    total = np.array([np.sqrt(np.mean(off ** 2)), off.max()])
    own = np.abs(point[:, 1:] - solved[:, 1:]) if len(point) == len(solved) else np.zeros((1, 1))
    # A circuit whose watched nodes hardly move has no error to share out: a microvolt at least.
    limit = np.maximum(np.maximum(1e-6, 0.01 * total), [np.sqrt(np.mean(own ** 2)), own.max()])
    np.savez(path + ".npz", solved=solved, limit=limit, total=total)
    return solved, limit, total


def one(deck):
    name = os.path.basename(deck)[:-4]
    path = f"{folder}/{name}"
    try:
        solved, limit, total = told(path, deck)
    except (SystemExit, Exception) as why:  # noqa: BLE001
        solved, limit, total, told_why = None, None, np.full(2, np.nan), str(why)[-80:].replace("\n", " ")
    lines, base = [], None
    for build, driver in builds:
        out = f"{path}.{build}.out"
        done = subprocess.run([PERF, "stat", "-x", ",", "-e", "instructions:u", driver, deck, out, "workers=1", "repeats=1", "bypass=budget"], capture_output=True, text=True)
        text = open(out).read() if os.path.exists(out) else ""
        if "\nstatus complete" not in text:
            lines.append([name, build, "not complete", done.stderr.strip()[-60:].replace("\n", " ")])
            continue
        os.remove(out)
        rows = np.array([[float(v) for v in line.split()[1:]] for line in text.split("\n") if line.startswith("row")])
        cost = next(float(l.split(",")[0]) for l in done.stderr.split("\n") if "instructions" in l) / 1e6
        base = base or cost
        counts = {key: (re.search(rf"^{key} (\d+)", text, re.M) or [0, "-"])[1] for key in ("evaluations", "iterations")}
        share, uv = ("no reference: " + told_why if solved is None else "grid moves"), ["", ""]
        if solved is not None and len(rows) == len(solved) and np.abs(rows[:, 0] - solved[:, 0]).max() <= 1e-9 * solved[-1, 0]:
            off = np.abs(rows[:, 1:] - solved[:, 1:])
            size = np.sqrt(np.mean(off ** 2)), off.max()
            share, uv = f"{max(size[0] / limit[0], size[1] / limit[1]):.4f}", [f"{1e6 * v:.4g}" for v in size]
        lines.append([name, build, f"{cost / base:.4f}", share, *uv, counts["evaluations"], counts["iterations"], str(len(rows)), f"{cost:.0f}", f"{1e3 * total[0]:.3f}"])
    return lines


had = {line.split("\t")[0] for line in open(into)} if os.path.exists(into) else set()
wanted = sorted((d for d in given[3:split] if os.path.basename(d)[:-4] not in had), key=os.path.getsize)
with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("AT_ONCE", 8))) as pool, open(into, "a") as out:
    if out.tell() == 0:
        print("circuit", "build", "instructions over today's", "added error over its limit", "rms uV", "worst uV", "evaluations", "iterations", "points", "millions", "total error of ngspice's point, mV", sep="\t", file=out)
    for future in concurrent.futures.as_completed([pool.submit(one, deck) for deck in wanted]):
        for line in future.result():
            print(*line, sep="\t", file=out, flush=True)
