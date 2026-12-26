#!/usr/bin/env python3
"""One circuit that stands written twice, as our core reads it and as ngspice does: both waveforms looked at first, then both timed in turns.

    build/timed.sh python3 -B two_decks.py <ours.txt> <theirs.cir> driver=<vs-driver> engine=<its commit> [cores=1,4] [runs=3]
                                           [ngspice=<serial build>] [openmp=<its OpenMP build>] [careful=<a deck of ngspice's>] [serial=no] [solver=Sparse] [bypass=yes]

`theirs.cir` ends in a `.control` part with `rusage all` and one `wrdata <file> v(..) ..` of the nodes that `ours.txt` watches, in that order.
Looked at: a node that moves less than half as far on one side stops the script (compare.refuse_still). Printed: the rms and the worst distance of
the two along the waveform, over the largest swing, and with `careful` each one's own rms from that run. `cores=` alone looks and does not time. Our answers are the
same bytes at every number of cores, or it stops. Times: ngspice's `Total analysis time` against our circuit build and run, nothing read or written in either; the
serial build on one core, on more the faster of it and the OpenMP build with as many threads (`serial=no`: that one alone). Medians, least and most. A deck
whose `.options` lack `klu` runs Sparse 1.3, ten times slower on a large circuit: it is refused unless `solver=Sparse` says so.
`bypass=yes`: ngspice also with its option `bypass=1`, off by default, which keeps a transistor whose terminals hardly moved: looked at like the rest, and in the race.
"""
import os
import re
import statistics
import subprocess
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import compare  # noqa: E402
import fastest  # noqa: E402

files = [w for w in sys.argv[1:] if "=" not in w]
o = {"cores": "1,4", "runs": "3", "ngspice": compare.NGSPICE, "openmp": compare.NGSPICE.replace("/ng/", "/ng-omp/"), "careful": "", "serial": "yes", "solver": "KLU", "bypass": "no"} | dict(w.split("=", 1) for w in sys.argv[1:] if "=" in w)
if len(files) != 2 or not {"driver", "engine"} <= o.keys():
    sys.exit(__doc__)
made = subprocess.run(["git", "-C", HERE, "log", "-1", "--format=%ct", o["engine"]], capture_output=True, text=True).stdout.strip()
if not made or os.path.getmtime(o["driver"]) < int(made):
    sys.exit(f"the driver is older than {o['engine']}, or there is no such commit: which engine is it?")
places, counts = fastest.real_cores(), [int(n) for n in o["cores"].split(",") if n]
if len(places) < max(counts, default=1):
    sys.exit(f"{len(places)} real cores here, {max(counts)} asked")


def theirs(work, deck, cores, build, threads, bypass=False):
    text = open(deck).read()
    if bypass:
        text = re.sub(r"(?m)^\.options ", ".options bypass=1 ", text, count=1)
    out = os.path.join(work, re.search(r"(?m)^wrdata (\S+)", text)[1])
    if threads:
        text = text.replace(".control\n", f".control\nset num_threads={threads}\n", 1)
    open(os.path.join(work, "x.cir"), "w").write(text)
    log, _ = fastest.held_to(places[:cores], [build, "-b", "x.cir"], work)
    if ("Using KLU" in log) != (o["solver"] == "KLU"):
        sys.exit(f"asked for {o['solver']} of ngspice, and {deck} ran the other solver")
    return float(re.search(r"Total analysis time \(seconds\) = (\S+)", log)[1]), np.loadtxt(out, skiprows=1, ndmin=2)


def ours(work, cores):
    out = os.path.join(work, "ours.out")
    fastest.held_to(places[:cores], [o["driver"], os.path.abspath(files[0]), out, f"workers={cores}", "repeats=1"], work)
    p = compare.parse_core(open(out).read())
    if p["status"] != "complete":
        sys.exit(f"ours: {p['status']}")
    names = next(line.split()[1:] for line in open(files[0]) if line.startswith("watch "))
    at = [p["columns"].index("time")] + [p["columns"].index(f"v({n})") for n in names]
    return (p["build_ns"] + p["run_ns"][0]) * 1e-9, np.array(p["rows"])[:, at], p["steps"]["iterations"]


def apart(a, b, scale):
    """The rms and the worst distance of two waveforms at every time either has, over `scale`."""
    t = np.union1d(a[:, 0], b[:, 0])
    d = np.column_stack([np.interp(t, a[:, 0], a[:, k]) - np.interp(t, b[:, 0], b[:, k]) for k in range(1, a.shape[1])]) / scale
    return float(np.sqrt((d ** 2).mean())), float(np.abs(d).max())


with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
    name = os.path.basename(files[0]).removesuffix(".txt")
    _, their_rows = theirs(work, files[1], 1, o["ngspice"], 0)
    _, our_rows, iterations = ours(work, 1)
    if their_rows.shape[1] != our_rows.shape[1]:
        sys.exit("the two decks do not watch the same nodes")
    compare.refuse_still(name, their_rows.tolist(), our_rows.tolist())
    swings = np.ptp(their_rows[:, 1:], axis=0)
    rms, worst = apart(our_rows, their_rows, swings.max())
    print(f"{name}, engine {o['engine']}: {len(swings)} nodes looked at, swinging {swings.min():.3g} to {swings.max():.3g} V in ngspice; {len(our_rows)} points for {len(their_rows)}, {iterations} iterations; apart by {rms:.2e} rms, {worst:.2e} at worst, of the largest swing")
    if o["careful"]:
        _, fine = theirs(work, o["careful"], 1, o["ngspice"], 0)
        print(f"  rms from the careful run of {len(fine)} points: ours {apart(our_rows, fine, swings.max())[0]:.3e}, ngspice {apart(their_rows, fine, swings.max())[0]:.3e}")
    bypassed = None
    if o["bypass"] == "yes":
        _, bypassed = theirs(work, files[1], 1, o["ngspice"], 0, True)
        compare.refuse_still(name + " with bypass=1", bypassed.tolist(), our_rows.tolist())
        rms, worst = apart(bypassed, their_rows, swings.max())
        print(f"  ngspice with bypass=1: {len(bypassed)} points; from ngspice without {rms:.2e} rms, {worst:.2e} at worst, of the largest swing")
    for n in counts:
        sides = ({"serial": (o["ngspice"], 0, False)} if n == 1 or o["serial"] == "yes" else {}) | ({f"OpenMP, {n} threads": (o["openmp"], n, False)} if n > 1 else {})
        if bypassed is not None:
            sides |= {f"{side}, bypass=1": (build, threads, True) for side, (build, threads, _) in list(sides.items())}
        took = {side: [] for side in sides} | {"ours": []}
        for _ in range(int(o["runs"])):
            for side, (build, threads, bypass) in sides.items():
                seconds, rows = theirs(work, files[1], n, build, threads, bypass)
                took[side].append(seconds)
                if apart(rows, bypassed if bypass else their_rows, swings.max())[1] > 1e-6:
                    print(f"  {side}: {apart(rows, bypassed if bypass else their_rows, swings.max())[1]:.1e} from the serial build at worst")
            seconds, rows, _ = ours(work, n)
            took["ours"].append(seconds)
            if not np.array_equal(rows, our_rows):
                sys.exit(f"ours differs on {n} cores")
        best = min(sides, key=lambda side: statistics.median(took[side]))
        middle = {side: statistics.median(v) for side, v in took.items()}
        print(f"  {n} core(s): ours {middle['ours']:.4g} s ({min(took['ours']):.4g} to {max(took['ours']):.4g}), ngspice {o['solver']} {best} {middle[best]:.4g} s ({min(took[best]):.4g} to {max(took[best]):.4g}): {middle[best] / middle['ours']:.1f} times; ngspice " + ", ".join(f"{side} {middle[side]:.4g}" for side in sides), flush=True)
