#!/usr/bin/env python3
"""The front of error against instructions, by the step rule's knobs, on the built program: nothing is compiled here.

    python3 front.py run <out.jsonl> <set> [circuit ...]     one JSON line a run; what <out.jsonl> has is passed over
    python3 front.py anatomy <out.jsonl>                     what holds the steps at the defaults, a circuit a line
    python3 front.py table <out.jsonl> <set>                 work at equal error against the longest step's curve

$DRIVER is the core's driver (vs-driver), $WORK the folder of the decks and careful runs, $JOBS the runs side by side.
Work is instructions in user mode of a run on one thread, less those of the same run cut off after its first steps: the transient's loop alone.
Error is over each watched node's own swing, against a careful run of the same program (a sixteenth of the longest step, tolerances a hundredth),
read three ways: at the run's own points, along the lines between them at the careful run's times, and along a cubic at those times.
"""
import collections
import json
import math
import multiprocessing
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

P = "/home/omare/Documents/Projects/Ongoing/spice-work/"
C, A, F = P + "coverage/decks/", P + "rivals/try/awake/", P + "claude/work/final/decks/"
DRIVER = os.environ.get("DRIVER", P + "claude/work/bin/final/bin/vs-driver")
WORK = os.environ.get("WORK", "/dev/shm/fewer-steps")
PERF = "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf"
JOBS, LIMIT = int(os.environ.get("JOBS", 6)), 1500

KINDS = {
    "logic": "logic_1k logic_10k logic_10k_awake logic_1k_t50 logic_1k_pwl tran_chain_1k adder_monte_carlo cell_corners pulse_train clocktree",
    "wires": "logic_1k_rc mesh_600 tran_post_2k bus_32", "memory": "sram_1k latch sense_amp_column strongarm_offset",
    "amplifier": "opamp_loop opamp_two_stage chain_analog filter_bank_1k", "sampler": "sampler_1k crossing", "ring": "ring_1k ring_pss_1k soi_ring",
    "resonator": "lc_vco crystal_oscillator colpitts", "power": "charge_pump load_switch", "bipolar": "ecl_chain_1k", "layout": "digital_pll", "finfet": "asap7_500", "kit": "drawn_10k",
}
# The table's circuits that refuse over 5% of their steps at the defaults (refused.py), beside those above: judged against ngspice's careful run.
REFUSING = "pchip g1310 mux8 smult20 mcnc_latch chip2 pc_frame mem_plus add20 todd3 schmitecl gm17"
LONG = {"smult20", "chip2", "pc_frame"}  # over a minute a run: at one tolerance and not five
KIND = {name: kind for kind, names in KINDS.items() for name in names.split()}
KIND["clocktree_unlike"] = "unlike"
KIND |= {name: "refusing" for name in REFUSING.split()}
OWN = {"logic_10k_awake": A, "drawn_10k": A, "logic_10k": A, "digital_pll": F, "asap7_500": F, **dict.fromkeys(("clocktree", "clocktree_unlike"), os.path.join(os.path.dirname(os.path.abspath(__file__)), "decks/"))}
# A sixteenth of the longest step at a hundredth of the tolerances; where the program stops there (logic_1k_rc) at a tenth of them.
CARES = [(1 / 16, {"reltol": 1e-3 * k, "vntol": 1e-6 * k, "abstol": 1e-12 * k, "chgtol": 1e-14 * k, "trtol": 1.}) for k in (.01, .1)]
FREE = 1e9  # times the longest step: the run's end bounds it
SETS = {
    "cap": {f"m{m:g}": (m, {}) for m in (4, 2, 1, .5, .25)},
    "free": {f"free t{t:g}": (FREE, {"trtol": t}) for t in (7, 1, .3, .1, .03)},
    # After the first reading, to close the curves that ended above the default's error: it can only raise the work read there.
    "tighter": {**{f"free t{t:g}": (FREE, {"trtol": t}) for t in (.01, 3e-3, 1e-3, 3e-4)}, **{f"q16 t{t:g}": (FREE, {"chgtol": 1e-16, "trtol": t}) for t in (.07, .02, 7e-3)}},
    # trial.patch's margin, at five tolerances; $DRIVER is the patched program.
    "margin": {f"s{s:g} n{n:g}": (1, {"trial.safe": s, "reltol": 1e-3 * n, "vntol": 1e-6 * n, "abstol": 1e-12 * n, "chgtol": 1e-14 * n}) for s in (1, .95, .9, .8, .7) for n in (.999, .9995, 1, 1.0005, 1.001)},
    # guess.patch's parabola, at five tolerances; $DRIVER is the program built with it, of BSIM4 and BSIM-CMG alone.
    "guess": {f"c{c:g} n{n:g}": (1, {"trial.curve": c, "reltol": 1e-3 * n, "vntol": 1e-6 * n, "abstol": 1e-12 * n, "chgtol": 1e-14 * n}) for c in (0, 1, .5) for n in (.999, .9995, 1, 1.0005, 1.001)},
    "charge": {f"q16 t{t:g}": (FREE, {"chgtol": 1e-16, "trtol": t}) for t in (70, 20, 7, 2, .7, .2)},
}


def deck_of(name):
    return open(OWN[name] + name + ".txt" if name in OWN else C + name + ".tran.txt").read()


def longest_of(core):
    word, step, end, *own = re.search(r"^tran .*$", core, re.M)[0].split()
    return float(step), float(end), float(own[0]) if own else min(float(step), float(end) / 50)


def go(name, core, step, end, longest, options, work):
    """One process: (instructions, counts, rows), or why there are none."""
    core = re.sub(r"^tran .*$", f"tran {step!r} {end!r} {longest!r}", core, count=1, flags=re.M)
    with open(work + "/deck", "w") as file:
        file.write(core)
    call = [PERF, "stat", "-x,", "-o", work + "/perf", "-e", "instructions:u", DRIVER, work + "/deck", work + "/answers", "workers=1", "repeats=1", *(f"{'' if '.' in k else 'accuracy.'}{k}={v}" for k, v in options.items())]
    try:
        done = subprocess.run(call, capture_output=True, text=True, timeout=LIMIT)
    except subprocess.TimeoutExpired:
        return f"over {LIMIT} s"
    if done.returncode or not os.path.exists(work + "/answers"):
        return (done.stderr or str(done.returncode)).split("\n")[0][:120]
    text = open(work + "/answers").read()
    if re.search(r"^status (.*)$", text, re.M)[1] != "complete":
        return re.search(r"^status (.*)$", text, re.M)[1]
    counts = re.search(r"^steps accepted (\d+) rejected (\d+) iterations (\d+)", text, re.M)
    rows = np.array([[float(v) for v in line.split()[1:]] for line in text.splitlines() if line.startswith("row ")])
    return int(open(work + "/perf").read().split("\n")[2].split(",")[0]), [int(v) for v in counts.groups()], rows


def careful(name):
    """The careful run, kept: (times, unknowns)."""
    kept = f"{WORK}/{name}.npy"
    if KIND[name] == "refusing":
        path = P + f"coverage/fine/{name}.tran.json"
        rows = json.load(open(path))["rows"] if os.path.exists(path) else []
        return np.array(rows) if rows else "none"
    if not os.path.exists(kept):
        core = deck_of(name)
        step, end, longest = longest_of(core)
        for m, options in CARES:
            with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
                out = go(name, core, step, end, longest * m, options, work)
            if not isinstance(out, str):
                break
            print(name, "careful at reltol", options["reltol"], out, flush=True)
        if isinstance(out, str):
            return out
        np.save(kept + f".{os.getpid()}.npy", out[2])
        os.replace(kept + f".{os.getpid()}.npy", kept)
    return np.load(kept)


def cubic(t, x, at):
    """`x` at `at` by the cubic through the four points about it (Catmull's, for unequal steps), the line in the first and last piece."""
    k = np.clip(np.searchsorted(t, at, side="right") - 1, 0, len(t) - 2)
    u, line = (at - t[k]) / (t[k + 1] - t[k]), None
    line = x[k] + u[:, None] * (x[k + 1] - x[k])
    inside = (k > 0) & (k < len(t) - 2)
    j, v, h = k[inside], u[inside][:, None], (t[k + 1] - t[k])[inside][:, None]
    left, right = ((t[j] - t[j - 1])[:, None], (t[j + 2] - t[j + 1])[:, None])
    d0, d1, d2 = (x[j] - x[j - 1]) / left, (x[j + 1] - x[j]) / h, (x[j + 2] - x[j + 1]) / right
    m0, m1 = (d0 * h + d1 * left) / (h + left), (d1 * right + d2 * h) / (h + right)
    line[inside] = (1 + 2 * v) * (1 - v) ** 2 * x[j] + v * (1 - v) ** 2 * h * m0 + v * v * (3 - 2 * v) * x[j + 1] + v * v * (v - 1) * h * m1
    return line


def errors(rows, fine):
    """Over the swing, for each reading: the root mean square over all nodes, the worst node's, and the most."""
    swing = np.ptp(fine[:, 1:], axis=0)
    live = swing > 1e-3 * swing.max()
    t, x, f, fx = rows[:, 0], rows[:, 1:][:, live], fine[:, 0], fine[:, 1:][:, live]
    even = np.linspace(0, f[-1], 4001)
    truth = cubic(f, fx, even)
    out = {}
    for word, away in (("own", x - cubic(f, fx, t)), ("line", np.stack([np.interp(even, t, x[:, n]) for n in range(x.shape[1])], 1) - truth), ("cubic", cubic(t, x, even) - truth)):
        away = away / swing[live]
        node = np.sqrt((away ** 2).mean(0))
        out[word] = [float(np.sqrt((node ** 2).mean())), float(node.max()), float(np.abs(away).max())]
    return out


def corners(core, end):
    """Every source's corners up to the end."""
    found = {0., end}
    for line in core.splitlines():
        word, *rest = line.split() or [""]
        if word == "vpulse":
            _, _, delay, rise, fall, width, period = map(float, rest[2:9])
            k = 0
            while delay + k * period < end and k < 100_000:
                at = delay + k * period
                found |= {at, at + rise, at + rise + width, at + rise + width + fall}
                k += 1
                if not period > 0:
                    break
        elif word == "vpwl":
            found |= {float(v) for v in rest[2::2]}
        elif word == "vsine":
            found.add(float(rest[5]))
        elif word == "vexp":
            found |= {float(rest[4]), float(rest[6])}
    return np.array(sorted(c for c in found if c <= end))


def anatomy(times, core, longest, end):
    """How many steps of a run are held by what: the longest length, a corner ahead, the growth behind a corner, the truncation test."""
    at, h, held = corners(core, end), np.diff(times), collections.Counter()
    ends = np.array([np.abs(at - t).min() < 1e-6 * longest for t in times])
    for k, one in enumerate(h):
        behind = ends[k]
        ahead = ends[k + 1] or (k + 2 < len(times) and ends[k + 2] and abs(h[k + 1] / one - 1) < 1e-6)
        held["longest" if one > .999 * longest else "corner" if ahead else "behind" if behind or (k and one > 1.999 * h[k - 1]) else "error"] += 1
    return dict(held, corners=int(ends.sum()) - 1)


def one(job):
    name, word, (m, options) = job
    core, row = deck_of(name), {"circuit": name, "kind": KIND[name], "set": word}
    step, end, longest = longest_of(core)
    fine = careful(name)
    if isinstance(fine, str) and fine != "none":
        return {**row, "refused": "careful: " + fine}
    most = min(longest * m, end)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        out = go(name, core, step, end, most, options, work)
        # As short as the start allows: a run from given volts may need more than its first instant.
        for part in (1e-9, 1e-6, 1e-4):
            base = go(name, core, step, end * part, end * part, options, work)
            if not isinstance(base, str):
                break
    if isinstance(out, str) or isinstance(base, str):
        return {**row, "refused": out if isinstance(out, str) else "base: " + base}
    return {**row, "work": out[0] - base[0], "base": base[0], "counts": out[1], "errors": None if isinstance(fine, str) or fine[-1, 0] < .999 * end or fine.shape[1] != out[2].shape[1] else errors(out[2], fine), "held": anatomy(out[2][:, 0], core, most, end)}


def run():
    out, sets, names = sys.argv[2], sys.argv[3], sys.argv[4:] or [n for n in KIND if KIND[n] not in ("refusing", "unlike") or sys.argv[3] == "margin"]
    os.makedirs(WORK, exist_ok=True)
    had = {(r["circuit"], r["set"]) for r in map(json.loads, open(out))} if os.path.exists(out) else set()
    with multiprocessing.Pool(JOBS) as pool:
        for name, fine in zip(names, pool.imap(careful, names, 1)):
            print("careful", name, fine if isinstance(fine, str) else len(fine), flush=True)
        jobs = [(n, w, s) for n in names for w, s in SETS[sets].items() if (n, w) not in had and not (n in LONG and sets == "margin" and not w.endswith("n1"))]
        jobs.sort(key=lambda job: job[0] in LONG)
        for row in pool.imap_unordered(one, jobs, 1):
            with open(out, "a") as file:
                file.write(json.dumps(row) + "\n")


def rows_of(path):
    found = collections.defaultdict(dict)
    for r in map(json.loads, open(path)):
        found[r["circuit"]][r["set"]] = r
    return found


if __name__ == "__main__":
    {"run": run}[sys.argv[1]]()
