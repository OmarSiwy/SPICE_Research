#!/usr/bin/env python3
"""KILL.md: operating points two ways, cell by cell: judge.py <out.tsv> <vs-driver A> <vs-driver B> <deck.txt>...
Each deck as it is and, where it has any, with its nodesets taken out (`bare`), one thread. A row: instructions and iterations of either, whether every unknown has the same bits, the cells
(`PAIRS`), those a nodeset names, how many stand as asked by either; `lost`: as asked in A, not in B; `astray`: cells nobody names that A decides and B has on another side or in the middle,
`decided`: the other way round; `told` by C15. Where a point moved: its distance from its own careful one over Newton's bound; the farthest a node moves in 1 ns with every source still;
and `holdable`: named cells that B does not have as asked, although begun at the named volts from B's point they stand there after that nanosecond.
Behind the table the sums, by kind of circuit too."""
import collections
import concurrent.futures
import math
import os
import re
import subprocess
import sys
import tempfile

PERF = "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf"
PAIRS = ((r"q(\d+_\d+|\d+)", "qb{}"), (r"q(\d+_\d+)", "n{}"), (r"s(\d+)", "t{}"), (r"l(\d+)", "lb{}"), (r"x(\d+)", "y{}"), (r"y(\d+)", "z{}"), (r"q", "qb"), (r"sh", "rh"), (r"p(\d+)", "q{}"))
CAREFUL = ("accuracy.reltol=1e-06", "accuracy.vntol=1e-09", "accuracy.abstol=1e-15")
TIME = ("bypass=none", "published=updated", "accuracy.itl4=60", *CAREFUL, "accuracy.trtol=7e3")
COLUMNS = "deck variant instructions_a instructions_b ratio iterations_a iterations_b bits cells asked as_asked_a as_asked_b lost astray decided told_a told_b off still holdable note".split()
NINE = "sampler_100 sampler_100_t50 sampler_1k sampler_1k_t50 sampler_10k sense_amp_column sram_100 sram_1k sram_10k"


def solve(driver, text, pins=(), limit=400):
    with tempfile.TemporaryDirectory() as room:
        open(f"{room}/d", "w").write(text)
        try:
            subprocess.run([PERF, "stat", "-x,", "-e", "instructions:u", "-o", f"{room}/n", driver, f"{room}/d", f"{room}/o", "workers=1", "repeats=1", *pins], capture_output=True, timeout=limit)
            said = open(f"{room}/o").read()
        except (subprocess.TimeoutExpired, FileNotFoundError):
            return None
        count = int(re.search(r"^(\d+),", open(f"{room}/n").read(), re.M)[1])
    if "\nstatus complete" not in said:
        return None
    names = re.search(r"^columns (?:all )?(.*)$", said, re.M)[1].split()
    last = re.findall(r"^row (.*)$", said, re.M)[-1].split()
    told = re.search(r"^undecided (\d+)", said, re.M)
    rungs = re.search(r"^continuation \S+ (.*)$", said, re.M)
    volts = {n[2:-1]: float(v) for n, v in zip(names, last) if n.startswith("v(")}
    return {"volts": volts, "bits": last, "told": int(told[1]) if told else 0, "count": count, "iterations": sum(map(int, re.findall(r"=(\d+)", rungs[1]))) if rungs else 0}


def still(text, volts):
    out = []
    for line in text.splitlines():
        w = line.split()
        if not w or w[0] in ("nodeset", "watch", "op", "tran"):
            continue
        out.append(f"vdc {w[1]} {w[2]} {w[3]}" if w[0] in ("vpulse", "vsine") else f"vdc {w[1]} {w[2]} {w[4]}" if w[0] == "vpwl" else line)
    return "\n".join([*out, *(f"start {n} {v!r}" for n, v in volts.items()), "tran 5e-11 1e-9"]) + "\n"


def look(job):
    deck, bare = job
    text = re.sub(r"(?m)^(tran|ac|dc) .*$", "op", re.sub(r"(?m)^(watch|census|toggle|crossing) .*\n?", "", open(deck).read()))
    text = re.sub(r"(?m)^nodeset .*\n?", "", text) if bare else text
    sets = {w[1]: float(w[2]) for w in map(str.split, text.splitlines()) if w and w[0] == "nodeset"}
    row = dict.fromkeys(COLUMNS, "")
    row.update(deck="/".join(deck.split("/")[-2:])[:-4], variant="bare" if bare else "named" if sets else "plain")
    a, b = (solve(driver, text) for driver in (A, B))
    if a is None or b is None:
        row["note"] = {(1, 0): "A has none", (0, 1): "LOST", (1, 1): "neither"}[(int(a is None), int(b is None))]
        if a is not None or b is None:
            return row
    v = b["volts"]
    top = max(map(abs, v.values()), default=0)
    cells = list(dict.fromkeys((m[0], other.format(*m.groups())) for p in v for form, other in PAIRS if (m := re.fullmatch(form, p)) and other.format(*m.groups()) in v))

    def side(at, cell):
        apart = at[cell[0]] - at[cell[1]]
        return 0 if abs(apart) < top / 10 else 1 if apart > 0 else -1

    asked = {c: 1 if sets.get(c[0], 0) > sets.get(c[1], 0) else -1 for c in cells if (c[0] in sets or c[1] in sets) and sets.get(c[0], 0) != sets.get(c[1], 0)}
    row.update(instructions_b=b["count"], iterations_b=b["iterations"], cells=len(cells), asked=len(asked), as_asked_b=sum(side(v, c) == w for c, w in asked.items()), told_b=b["told"])
    if a is not None:
        u = a["volts"]
        row.update(instructions_a=a["count"], ratio=f"{b['count'] / a['count']:.4f}", iterations_a=a["iterations"], bits="same" if a["bits"] == b["bits"] else "moved", told_a=a["told"],
                   as_asked_a=sum(side(u, c) == w for c, w in asked.items()), lost=sum(side(u, c) == w != side(v, c) for c, w in asked.items()),
                   astray=sum(side(u, c) not in (0, side(v, c)) for c in cells if c not in asked), decided=sum(side(u, c) == 0 != side(v, c) for c in cells if c not in asked))
    if row["bits"] != "same":
        fine = solve(B, text, CAREFUL)
        row["off"] = f"{max(abs(fine['volts'][n] - v[n]) / (1e-3 * max(abs(v[n]), abs(fine['volts'][n])) + 1e-6) for n in v):.1e}" if fine else "none"
        after = solve(B, still(text, v), TIME, 900)
        row["still"] = f"{max(abs(after['volts'][n] - v[n]) for n in v):.1e}" if after else "none"
    missed = [c for c, w in asked.items() if side(v, c) != w]
    if missed:
        begun = dict(v)
        for c in missed:
            begun.update({n: sets[n] for n in c if n in sets})
        after = solve(B, still(text, begun), TIME, 900)
        row["holdable"] = sum(side(after["volts"], c) == asked[c] for c in missed) if after else "none"
    return row


if __name__ == "__main__":
    out, A, B, *decks = sys.argv[1:]
    jobs = [(d, bare) for d in decks for bare in ((False, True) if re.search(r"(?m)^nodeset ", open(d).read()) else (False,))]
    rows = []
    with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("AT_ONCE", "10"))) as crew, open(out, "w") as file:
        print(*COLUMNS, sep="\t", file=file)
        for row in crew.map(look, jobs):
            rows.append(row)
            print(*(row[c] for c in COLUMNS), sep="\t", file=file, flush=True)
    for variant in ("plain", "bare", "named"):
        these = [r for r in rows if r["variant"] == variant]
        if not these:
            continue
        total = lambda key: sum(r[key] for r in these if isinstance(r[key], int))
        ratios = [(float(r["ratio"]), r["deck"]) for r in these if r["ratio"]]
        print(f"{variant}: {len(these)} decks,", *(f"{n} {k}" for k, n in collections.Counter(r["note"] or r["bits"] for r in these).items()), "| ratio mean %.4f, most %.4f %s" % (math.exp(sum(math.log(r) for r, _ in ratios) / max(1, len(ratios))), *max(ratios, default=(0, ""))))
        print("  ", *(f"{key} {total(key)}," for key in "cells asked as_asked_a as_asked_b lost astray decided told_a told_b holdable".split()))
        groups = collections.defaultdict(list)
        for r, deck in ratios:
            groups[re.sub(r"_(named|bare)$", "", deck).split("/")[-1]].append(r)
        slow = {k: math.exp(sum(map(math.log, v)) / len(v)) for k, v in groups.items()}
        print("   kinds over 1.002:", *(f"{k} {v:.3f}" for k, v in sorted(slow.items(), key=lambda p: -p[1]) if v > 1.002))
        for r in these:
            if r["note"] or r["lost"] or r["astray"] or r["holdable"] or (r["off"] and (r["off"] == "none" or float(r["off"]) > 1)) or (r["still"] and (r["still"] == "none" or float(r["still"]) > 1e-6)):
                print("   look:", *(f"{c}={r[c]}" for c in COLUMNS if r[c] not in ("", 0) and c not in ("instructions_a", "instructions_b")))
